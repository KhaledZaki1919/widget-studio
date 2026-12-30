import com.khaled.widgetstudio.spec.*
import java.io.File
import java.time.Instant
import java.time.ZoneId
import kotlinx.serialization.json.*

fun main(args: Array<String>) {
    val cases = Json.parseToJsonElement(File(args[0]).readText()).jsonObject
    val zone = ZoneId.of("Africa/Cairo")
    val runs = cases.getValue("runs").jsonArray
    for (item in runs) {
        val test = item.jsonObject
        val vars = test.getValue("state").jsonArray.map { StateVariable.parse(it.jsonObject) }
        var states = WidgetStates()
        for (event in test.getValue("taps").jsonArray) {
            val tap = StateTap("A", vars, event.jsonObject.getValue("run").jsonPrimitive.content)
            states = states.run(StateTap.parse(tap.payload)!!, Instant.parse(event.jsonObject.getValue("at").jsonPrimitive.content), zone)
            states = WidgetStates.parse(states.toJson())
        }
        for ((binding, expected) in test.getValue("shows").jsonObject) {
            val parts = binding.removeSurrounding("{{", "}}").split(".")
            val variable = vars.single { it.key == parts[1] }
            val metric = parts.getOrNull(2).orEmpty()
            val now = Instant.parse(test.getValue("at").jsonPrimitive.content)
            check(states.value(variable, "B", now, zone) == variable.initial)
            val v = states.metric(metric, variable, "A", now, zone, vars)!!
            check((if (metric == "progress") Math.round(v * 100).toDouble() else v) == expected.jsonPrimitive.double) { "$binding $v" }
        }
    }
    val a = StateVariable("a", formula = "add b 1")
    val b = StateVariable("b", formula = "sub a 1")
    check(StateMath.resolve(listOf(a, b), mapOf("a" to 0.0, "b" to 0.0)) == null)
    check(StateMath.resolve(listOf(a), mapOf("a" to 0.0)) == null)
    val invalid = cases.getValue("invalidCommands").jsonArray
    invalid.forEach { check(StateProgram.parse(it.jsonPrimitive.content) == null) }
    println("Kotlin: ${runs.size} scenarios, ${invalid.size} invalid commands")
    for (file in listOf("water", "daily-habits", "converted")) {
        val fixture = Json.parseToJsonElement(File(File(args[0]).parentFile,"$file.json").readText()).jsonObject
        val vars = fixture.getValue("state").jsonArray.map { StateVariable.parse(it.jsonObject) }
        val actions = fixture.getValue("layers").jsonArray.map { it.jsonObject }
            .filter { it["action"]?.jsonPrimitive?.content == "state.run" }.map { it.getValue("arg").jsonPrimitive.content }
        val now = Instant.parse("2027-01-01T22:30:00Z")
        val west = ZoneId.of("America/New_York")
        var store = WidgetStates()
        fun read(k: String, part: String = "", tz: ZoneId = zone, scope: String = "shared") =
            store.metric(part, vars.single { it.key == k }, scope, now, tz, vars)!!
        fun execute(command: String) {
            check(command in actions)
            val tap = StateTap("shared", vars, command)
            store = WidgetStates.parse(store.run(StateTap.parse(tap.payload)!!, now, zone).toJson())
        }
        if (file == "daily-habits") {
            check(actions.size == 4 && read("pending") == 4.0)
            for (action in actions) {
                val key = action.substringBefore(" ")
                execute(action)
                check(read("pending") == 3.0 && read(key,"day0") == 1.0 && read(key,"streak") == 1.0)
                check(read(key,"",west) == 0.0 && read(key,"",zone,"other") == 0.0)
                execute(action)
                check(read("pending") == 4.0 && read(key,"day0") == 0.0 && read(key,"streak") == 0.0)
            }
        } else {
            execute("cups += 1")
            check(read("cups") == 1.0 && read("cups","remaining") == 7.0 && read("cups","progress") == 0.125)
            check(read("cups","",west) == 0.0 && read("cups") == 1.0)
            execute("cups -= 1")
            check(read("cups") == 0.0 && read("cups","remaining") == 8.0 && read("cups","progress") == 0.0)
            repeat(25) { execute("cups += 1") }
            check(read("cups") == 20.0 && read("cups","progress") == 1.0 && read("cups","remaining") == 0.0)
        }
        println("Kotlin: fixture actions passed for $file")
    }
    val paged = Json.parseToJsonElement(File(File(args[0]).parentFile,"paged-habits.json").readText()).jsonObject
    val pager = paged.getValue("layers").jsonArray.mapNotNull { it.jsonObject["arg"]?.jsonPrimitive?.content }
    check(pager.size == 7)
    val pagedVars = paged.getValue("state").jsonArray.map { StateVariable.parse(it.jsonObject) }
    val instant = Instant.parse("2027-01-01T10:00:00Z")
    var saved = WidgetStates()
    for (index in listOf(1, 2, 0, 3, 4, 0, 5, 6, 0)) {
        saved = WidgetStates.parse(saved.run(StateTap("six", pagedVars, pager[index]), instant, zone).toJson())
        val preview = saved.preview(pagedVars, "six", instant, zone)
        if (index != 0) {
            check(preview.getValue("state.page").toDouble() == ((index + 1) / 2).toDouble())
            check(preview.getValue("state.pending").toDouble() == (6 - index).toDouble())
        }
    }
    val wrapped = saved.preview(pagedVars, "six", instant, zone)
    check(wrapped.getValue("state.page").toDouble() == 1.0 && wrapped.getValue("state.pending").toDouble() == 0.0)
    println("Kotlin: six habits, three pages and wraparound passed")
    val folder = File(args[0]).parentFile
    val rules = File("ios/WidgetKitCore/Sources/WidgetKitCore/Resources/Spec/tracker-migration.json").readText()
    fun migrate(text: String) = com.khaled.widgetstudio.ai.TrackerMigration.convert(Json.parseToJsonElement(text).jsonObject, rules)
    val input = File(folder, "reference.json").readText()
    check(migrate(input) == Json.parseToJsonElement(File(folder, "converted.json").readText()))
    for ((from,to) in listOf("increment" to "execute", "gte" to "unknown", "مشي" to "{{state.bad}}")) {
        check(runCatching { migrate(input.replace(from,to)) }.isFailure)
    }
    for (count in 1..3) {
        val names = JsonArray(List(count) { JsonPrimitive("مشي") })
        val result = migrate(input.replace("""["مشي", "قراية", "نوم بدري"]""", names.toString())
            .replace("\"default\": 8", "\"default\": 10"))
        check(result.getValue("fields").jsonArray.size == count)
        check(result.getValue("state").jsonArray.first().jsonObject.getValue("goal").jsonPrimitive.int == 10)
    }
    println("Kotlin: native migration and three invalid inputs passed")
}

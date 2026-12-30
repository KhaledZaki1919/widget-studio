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
}

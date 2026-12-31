package com.khaled.widgetstudio

import android.Manifest
import android.app.Application
import android.content.Context
import androidx.test.core.app.ApplicationProvider
import com.khaled.widgetstudio.ai.ExternalAI
import com.khaled.widgetstudio.data.DataGap
import com.khaled.widgetstudio.data.DataRequirements
import com.khaled.widgetstudio.data.LiveRepository
import com.khaled.widgetstudio.render.Icons
import com.khaled.widgetstudio.spec.BindingResolver
import com.khaled.widgetstudio.spec.Capabilities
import com.khaled.widgetstudio.spec.RenderContext
import com.khaled.widgetstudio.spec.StateTap
import com.khaled.widgetstudio.spec.TemplateLibrary
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.Shadows.shadowOf
import org.robolectric.annotation.Config
import java.io.File
import java.time.Instant
import java.time.ZoneId

/** A02: no network, a refused permission, and one taken away later (ADR-064). */
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [35])
class OfflineTest {
    private val app = ApplicationProvider.getApplicationContext<Application>()
    private val live by lazy { LiveRepository(app) }

    @Before
    fun load() {
        Icons(app.assets)
        Capabilities.load(app.assets)
    }

    private fun storeWeather(hoursAgo: Long) {
        val body = """{"current":{"temperature_2m":31.4,"weather_code":0,"is_day":1},"daily":{"time":["2026-12-31"],"weather_code":[0],"temperature_2m_max":[33],"temperature_2m_min":[20]}}"""
        app.getSharedPreferences("live", Context.MODE_PRIVATE).edit()
            .putString("weather", """{"body":$body,"city":"القاهرة","fetched":${System.currentTimeMillis() - hoursAgo * 3_600_000},"aqi":40}""")
            .putString("location", """{"lat":30.0,"lon":31.2,"city":"القاهرة","time":${System.currentTimeMillis()}}""").commit()
    }

    @Test
    fun aCounterWorksWithoutTheWeatherBesideIt() {
        val spec = ExternalAI.importWidget(File("../../ios/WidgetKitCore/Tests/WidgetKitCoreTests/Fixtures/WidgetState/designs/weather-water.json").readText()).spec
        val data = live.snapshot()
        assertNull(DataRequirements.gap(spec, live, data))
        live.runState(StateTap("mine", spec.state, "cups += 1"))
        val resolver = BindingResolver(spec, RenderContext(Instant.now(), "en", ZoneId.systemDefault(), data = live.snapshot(), stateScope = "mine"))
        assertEquals("--", resolver.render("{{weather.temp}}"))
        assertEquals("1 / 8", resolver.render("{{state.cups}} / {{state.cups.goal}}"))
    }

    @Test
    fun theMessageNamesWhatIsMissing() {
        val forecast = TemplateLibrary(app.assets).template("mono.weather.forecast")!!
        assertEquals("refused from the start", DataGap.NO_LOCATION, DataRequirements.gap(forecast, live, live.snapshot()))
        shadowOf(app).grantPermissions(Manifest.permission.ACCESS_COARSE_LOCATION)
        storeWeather(hoursAgo = 1)
        assertNotNull("an hour offline still shows the last weather", live.weather())
        assertNull(DataRequirements.gap(forecast, live, live.snapshot()))
        storeWeather(hoursAgo = 7)
        assertNull("yesterday's weather is never shown as now", live.weather())
        assertEquals(DataGap.NO_WEATHER, DataRequirements.gap(forecast, live, live.snapshot()))
        shadowOf(app).denyPermissions(Manifest.permission.ACCESS_COARSE_LOCATION)
        assertEquals("taken away later", DataGap.NO_LOCATION, DataRequirements.gap(forecast, live, live.snapshot()))
        shadowOf(app).grantPermissions(Manifest.permission.ACCESS_COARSE_LOCATION)
        storeWeather(hoursAgo = 0)
        assertNull("and back again", DataRequirements.gap(forecast, live, live.snapshot()))
    }
}

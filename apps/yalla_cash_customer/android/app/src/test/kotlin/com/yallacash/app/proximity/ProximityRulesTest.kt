package com.yallacash.app.proximity

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.util.Calendar
import java.util.TimeZone

private const val MINUTE = 60_000L
private const val HOUR = 60 * MINUTE

class ProximityRulesTest {
    private val zone = TimeZone.getTimeZone("Asia/Damascus")

    private fun at(day: Int, hour: Int, minute: Int = 0): Long =
        Calendar.getInstance(zone).apply {
            clear()
            set(2026, Calendar.DECEMBER, day, hour, minute)
        }.timeInMillis

    private val noon = at(14, 12)

    /** [metres] north of the first store. */
    private fun north(metres: Double) = 35.93 + metres / 111_195.0

    private fun store(id: String, metres: Double = 0.0, validUntil: Long? = null) =
        StoreAlert(id, "محل $id", north(metres), 36.63, "عنوان $id", "نص $id", validUntil)

    private fun config(vararg stores: StoreAlert, enabled: Boolean = true, fetchedAt: Long = noon) =
        ProximityConfig(enabled, stores.toList(), fetchedAt)

    private fun enter(
        state: ProximityState,
        config: ProximityConfig,
        vararg ids: String,
        now: Long = noon,
        position: Position? = null,
        shown: Boolean = false,
    ) = ProximityRules.onEnter(state, config, ids.toList(), position, shown, now, zone)

    @Test
    fun `one store notifies with exactly the administrator's text`() {
        val outcome = enter(ProximityState(), config(store("a")), "a")
        assertEquals("عنوان a", outcome.alert!!.title)
        assertEquals("نص a", outcome.alert!!.body)
        assertFalse(outcome.alert!!.silent)
    }

    @Test
    fun `staying or coming back within 300 metres never notifies again`() {
        val first = enter(ProximityState(), config(store("a")), "a").state
        assertNull(enter(first, config(store("a")), "a", now = noon + 7 * HOUR).alert)
    }

    @Test
    fun `after leaving beyond 300 metres the six hour cooldown still applies`() {
        val config = config(store("a"))
        val left = ProximityRules.onExit(enter(ProximityState(), config, "a").state, listOf("a"))
        val early = enter(left, config, "a", now = noon + 6 * HOUR - 1)
        assertNull(early.alert)
        // That visit is used up: no late notification while still there.
        assertNull(enter(early.state, config, "a", now = noon + 6 * HOUR).alert)
        val leftAgain = ProximityRules.onExit(early.state, listOf("a"))
        assertNotNull(enter(leftAgain, config, "a", now = noon + 6 * HOUR).alert)
    }

    @Test
    fun `at most three notifications on one calendar day`() {
        val stores = (1..5).map { store("$it", it * 1000.0) }.toTypedArray()
        val config = config(*stores)
        var state = ProximityState()
        val sent = (1..5).count { i ->
            val outcome = enter(state, config, "$i", now = noon + i * HOUR)
            state = outcome.state
            outcome.alert != null
        }
        assertEquals(3, sent)
        // Midnight on the phone's clock starts a new day.
        assertNull(enter(ProximityRules.onExit(state, listOf("4")), config, "4", now = at(14, 23, 59)).alert)
        assertNotNull(enter(state, config, "4", now = at(15, 0, 1)).alert)
    }

    @Test
    fun `the next day a store is ready again even without an exit`() {
        val config = config(store("a"), fetchedAt = at(15, 8))
        val visited = enter(ProximityState(), config(store("a")), "a").state
        assertNotNull(enter(visited, config, "a", now = at(15, 9)).alert)
        // ... but the cooldown counts across midnight.
        val late = enter(ProximityState(), config, "a", now = at(14, 23)).state
        assertNull(enter(late, config, "a", now = at(15, 4)).alert)
    }

    @Test
    fun `stores around the customer are combined and count once`() {
        val config = config(store("a"), store("b", 100.0), store("c", 400.0))
        val outcome = enter(
            ProximityState(), config, "a", position = Position(north(50.0), 36.63),
        )
        assertEquals(listOf("a", "b"), outcome.alert!!.stores.map { it.id })
        assertEquals("متجران بالقرب منك", outcome.alert!!.title)
        assertEquals(
            "محل a، محل b. اضغط لتشوف المتاجر والعروض القريبة.",
            outcome.alert!!.body,
        )
        assertEquals(1, outcome.state.alerts.size)
        // Both stores are used up and on cooldown.
        assertEquals(setOf("a", "b"), outcome.state.lastAlert.keys)
        assertEquals(setOf("a", "b"), outcome.state.disarmed.keys)
    }

    @Test
    fun `a store reached shortly after joins the shown notification silently`() {
        val config = config(store("a"), store("b", 500.0), store("c", 900.0))
        val first = enter(ProximityState(), config, "a").state
        val joined = enter(first, config, "b", now = noon + 10 * MINUTE, shown = true)
        assertTrue(joined.alert!!.silent)
        assertEquals(listOf("a", "b"), joined.alert!!.stores.map { it.id })
        assertEquals(1, joined.state.alerts.size)
        // One store's own text becomes the combined one naming both.
        assertEquals("متجران بالقرب منك", joined.alert!!.title)
        // The window counts from the sound, not from the last addition.
        val later = enter(joined.state, config, "c", now = noon + 16 * MINUTE, shown = true)
        assertFalse(later.alert!!.silent)
        assertEquals(listOf("c"), later.alert!!.stores.map { it.id })
        // A dismissed notification is never brought back.
        val dismissed = enter(first, config, "b", now = noon + 10 * MINUTE, shown = false)
        assertEquals(listOf("b"), dismissed.alert!!.stores.map { it.id })
        assertFalse(dismissed.alert!!.silent)
    }

    @Test
    fun `the administrator's combined text, with its placeholders filled in`() {
        val text = CombinedText("عروض في {count}", "{stores} — مرّ علينا ({count})")
        val stores = (1..6).map { store("$it", it * 10.0) }
        fun render(n: Int) = Alert(stores.take(n), silent = false, combined = text)
        assertEquals("عروض في متجران", render(2).title)
        assertEquals("محل 1، محل 2 — مرّ علينا (متجران)", render(2).body)
        assertEquals("عروض في 3 متاجر", render(3).title)
        assertEquals("محل 1، محل 2، محل 3، محل 4 وغيرها — مرّ علينا (6 متاجر)", render(6).body)
        assertEquals("11 متجراً", CombinedText.countLabel(11))
        // One store keeps exactly its own text.
        assertEquals("عنوان 1", render(1).title)
        assertEquals("نص 1", render(1).body)
    }

    @Test
    fun `store names are never read as placeholders or patterns`() {
        val odd = listOf(
            StoreAlert("x", "{count} \$1 \\n", 0.0, 0.0, "t", "b"),
            StoreAlert("y", "{stores}", 0.0, 0.0, "t", "b"),
        )
        val alert = Alert(odd, silent = false)
        assertEquals("{count} \$1 \\n، {stores}. اضغط لتشوف المتاجر والعروض القريبة.", alert.body)
        assertEquals("متجران بالقرب منك", alert.title)
    }

    @Test
    fun `the combined text goes through the same rules`() {
        val text = CombinedText("{count} قريبة", "{stores}")
        val config = config(store("a"), store("b", 100.0)).copy(combined = text)
        val outcome = enter(ProximityState(), config, "a", "b")
        assertEquals("متجران قريبة", outcome.alert!!.title)
        assertEquals("محل a، محل b", outcome.alert!!.body)
        assertEquals(1, outcome.state.alerts.size)
        assertEquals(setOf("a", "b"), outcome.state.lastAlert.keys)
        assertEquals(setOf("a", "b"), outcome.state.disarmed.keys)
        // Still at most three a day, also for several stores.
        val full = ProximityState(alerts = listOf(noon - 3 * HOUR, noon - 2 * HOUR, noon - HOUR))
        assertNull(enter(full, config, "a", "b").alert)
    }

    @Test
    fun `joining is still possible after the third notification of the day`() {
        val config = config(store("a"), store("b", 500.0))
        val two = ProximityState(alerts = listOf(noon - 2 * HOUR, noon - HOUR))
        val third = enter(two, config, "a").state
        val joined = enter(third, config, "b", now = noon + MINUTE, shown = true)
        assertTrue(joined.alert!!.silent)
        assertEquals(3, joined.state.alerts.size)
    }

    @Test
    fun `nothing is shown when the feature is off, expired, or the offer ended`() {
        assertNull(enter(ProximityState(), config(store("a"), enabled = false), "a").alert)
        val old = config(store("a"), fetchedAt = noon - CONFIG_MAX_AGE_MS - 1)
        assertNull(enter(ProximityState(), old, "a").alert)
        assertNull(enter(ProximityState(), config(store("a", validUntil = noon)), "a").alert)
        assertNotNull(enter(ProximityState(), config(store("a", validUntil = noon + 1)), "a").alert)
        assertNull(enter(ProximityState(), config(store("a")), "removed").alert)
    }

    @Test
    fun `setting the clock back does not block notifications for days`() {
        val config = config(store("a"), fetchedAt = noon)
        val state = ProximityState(
            lastAlert = mapOf("a" to noon + 72 * HOUR),
            alerts = List(3) { noon + 72 * HOUR },
            disarmed = mapOf("a" to noon + 72 * HOUR),
        )
        // Today stays blocked, at most one normal day.
        val today = enter(state, config, "a")
        assertNull(today.alert)
        assertNotNull(
            enter(today.state, config.copy(fetchedAt = at(15, 8)), "a", now = at(15, 9)).alert,
        )
    }

    @Test
    fun `fences follow the state of each store`() {
        val config = config(store("a"), store("b", 500.0))
        val state = ProximityState(disarmed = mapOf("b" to noon))
        val fences = ProximityRules.fences(state, config, null, noon)
        assertEquals(listOf("in:a", "out:b"), fences.map { it.id })
        assertEquals(listOf(150.0, 300.0), fences.map { it.radius })
        assertEquals(listOf(true, false), fences.map { it.onEnter })
        assertEquals("a", ProximityRules.enteredStoreId("in:a"))
        assertNull(ProximityRules.enteredStoreId("out:b"))
        assertEquals("b", ProximityRules.exitedStoreId("out:b"))
        assertTrue(ProximityRules.fences(state, config.copy(enabled = false), null, noon).isEmpty())
    }

    @Test
    fun `more stores than Android allows keeps the nearest and watches the area`() {
        val config = config(*(1..250).map { store("$it", it * 200.0) }.toTypedArray())
        val here = Position(north(50_000.0), 36.63)
        val fences = ProximityRules.fences(ProximityState(), config, here, noon)
        assertEquals(100, fences.size)
        assertTrue(fences.any { it.id == "in:250" })
        assertFalse(fences.any { it.id == "in:1" })
        val region = fences.last()
        assertEquals(REGION_FENCE, region.id)
        // Leaving the area happens before an unwatched store can be reached.
        val farthest = fences.dropLast(1).maxOf {
            ProximityRules.distance(here, store("x").copy(latitude = it.latitude))
        }
        assertTrue(region.radius < farthest)
    }

    @Test
    fun `distance is right to within a metre`() {
        assertEquals(150.0, ProximityRules.distance(Position(35.93, 36.63), store("a", 150.0)), 1.0)
    }
}

class ProximityJsonTest {
    private fun answer(store: String) = """{"enabled":true,"banner":null,"stores":[$store]}"""

    @Test
    fun `reads the server's answer`() {
        val config = ProximityJson.config(
            answer(
                """{"storeId":"s","storeName":"راما","latitude":35.93,"longitude":36.63,
                "title":"ت","body":"ن","offerId":"o","validUntil":"2026-12-14T09:00:00.000Z"}""",
            ),
            fetchedAt = 5,
        )
        val store = config.stores.single()
        assertEquals("راما", store.name)
        assertEquals(1_797_238_800_000L, store.validUntil)
        assertEquals(5, config.fetchedAt)
    }

    @Test
    fun `reads the administrator's combined text, or keeps the built-in one`() {
        fun combined(json: String) = ProximityJson.config(
            """{"enabled":true,"banner":null,"combined":$json,"stores":[]}""", 0,
        ).combined
        assertEquals(
            CombinedText("{count} هون", "{stores}"),
            combined("""{"title":" {count} هون ","body":"{stores}"}"""),
        )
        for (unusable in listOf(
            "null",
            "{}",
            """{"title":"{name}","body":"{stores}"}""",
            """{"title":"{count}","body":"بدون أسماء"}""",
            """{"title":"{count}","body":"{stores} }"}""",
            """{"title":" ","body":"{stores}"}""",
        )) {
            assertEquals(unusable, CombinedText.DEFAULT, combined(unusable))
        }
        // An older server sends no such field.
        assertEquals(
            CombinedText.DEFAULT,
            ProximityJson.config("""{"enabled":true,"stores":[]}""", 0).combined,
        )
    }

    @Test
    fun `a store without an end never expires by itself`() {
        val config = ProximityJson.config(
            answer("""{"storeId":"s","latitude":1,"longitude":2,"title":"t","body":"b","validUntil":null}"""), 0,
        )
        assertNull(config.stores.single().validUntil)
    }

    @Test
    fun `incomplete stores are left out`() {
        for (broken in listOf(
            """{"storeId":"s","latitude":null,"longitude":2,"title":"t","body":"b"}""",
            """{"storeId":"s","latitude":95,"longitude":2,"title":"t","body":"b"}""",
            """{"storeId":"s","latitude":1,"longitude":2,"title":" ","body":"b"}""",
            """{"latitude":1,"longitude":2,"title":"t","body":"b"}""",
        )) {
            assertTrue(broken, ProximityJson.config(answer(broken), 0).stores.isEmpty())
        }
    }

    @Test
    fun `the state survives storage`() {
        val state = ProximityState(
            disarmed = mapOf("a" to 1L),
            lastAlert = mapOf("a" to 2L, "b" to 3L),
            alerts = listOf(2L, 3L),
            shown = ShownAlert(listOf("a", "b"), 3L),
        )
        assertEquals(state, ProximityJson.state(ProximityJson.encode(state)))
        assertEquals(ProximityState(), ProximityJson.state(ProximityJson.encode(ProximityState())))
        assertEquals(ProximityState(), ProximityJson.state(null))
        assertEquals(ProximityState(), ProximityJson.state("{broken"))
    }
}

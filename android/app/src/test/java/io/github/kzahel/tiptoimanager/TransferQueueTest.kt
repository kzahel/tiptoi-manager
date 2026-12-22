package io.github.kzahel.tiptoimanager

import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder
import java.io.File
import java.io.IOException
import java.util.concurrent.CountDownLatch
import java.util.concurrent.Executors
import java.util.concurrent.TimeUnit

class TransferQueueTest {
    @get:Rule val temporary = TemporaryFolder()

    private val worker = Executors.newSingleThreadExecutor()

    @After fun stopWorker() {
        worker.shutdownNow()
        assertTrue(worker.awaitTermination(5, TimeUnit.SECONDS))
    }

    @Test fun executesInitialBatchInFifoOrderAndReportsIdle() {
        val ready = CountDownLatch(1)
        worker.execute { await(ready) }
        val idle = CountDownLatch(1)
        val order = mutableListOf<Int>()
        val queue = queue(idle)

        val ids = (1..3).map { number -> queue.add("Book $number") { order.add(number); "Done" } }
        assertEquals(ids, queue.state.value.queued.map { it.id })
        assertTrue(queue.state.value.isBusy)
        ready.countDown()
        await(idle)

        assertEquals(listOf(1, 2, 3), order)
        assertEquals(ids.reversed(), queue.state.value.recent.map { it.id })
        assertTrue(queue.state.value.recent.all { it.state == TransferState.COMPLETED })
        assertFalse(queue.state.value.isBusy)
    }

    @Test fun moreItemsCanBeQueuedWhileAnItemIsRunning() {
        val (started, release, idle) = List(3) { CountDownLatch(1) }
        val order = mutableListOf<String>()
        val queue = queue(idle)
        val first = queue.add("First") {
            order.add("First")
            progress("Writing", 42)
            started.countDown()
            await(release)
            "Done"
        }
        await(started)
        val second = queue.add("Second") { order.add("Second"); "Done" }
        val third = queue.add("Third") { order.add("Third"); "Done" }
        assertEquals(first, queue.state.value.active?.id)
        assertEquals(42, queue.state.value.active?.percent)
        assertEquals(listOf(second, third), queue.state.value.queued.map { it.id })
        assertEquals(listOf("First"), order)
        release.countDown()
        await(idle)
        assertEquals(listOf("First", "Second", "Third"), order)
    }

    @Test fun cancelingQueuedItemRemovesItImmediatelyAndOtherWorkRuns() {
        val (started, release, idle) = List(3) { CountDownLatch(1) }
        val queue = queue(idle)
        queue.add("First") { started.countDown(); await(release); "Done" }
        await(started)
        val canceled = queue.add("Cancel me") { error("Canceled item ran") }
        val next = queue.add("Next") { "Done" }

        queue.cancel(canceled)
        assertEquals(listOf(next), queue.state.value.queued.map { it.id })
        assertEquals(TransferState.CANCELED, queue.state.value.recent.single { it.id == canceled }.state)
        release.countDown()
        await(idle)

        assertEquals(TransferState.CANCELED, queue.state.value.recent.single { it.id == canceled }.state)
        assertEquals(TransferState.COMPLETED, queue.state.value.recent.single { it.id == next }.state)
    }

    @Test fun cancelingActiveInstallCleansPenStagingBeforeTheNextItemRuns() {
        val (copying, release, idle) = List(3) { CountDownLatch(1) }
        val queue = queue(idle)
        val volume = FakePenVolume()
        val pen = volume.pen("QUEUE-A01").also { volume.attach("tree", it) }
        val core = PenStorageCore(volume, object : LocalStorageOps {
            override fun availableBytes(directory: File) = Long.MAX_VALUE
            override fun syncDirectory(directory: File) = Unit
        })
        val bytes = FakePenVolume.gme(101, 128 * 1024)
        val source = temporary.newFile().apply { writeBytes(bytes) }
        val entry = CatalogEntry(101, "1", "https://cdn.ravensburger.de/db/applications/Book.gme", "Book.gme", bytes.size.toLong())
        volume.afterWriteChunk = { copying.countDown(); await(release) }

        val install = queue.add("Install") { core.install(core.scan("tree"), entry, source, cancellation) { _, _ -> }; "Done" }
        await(copying)
        val next = queue.add("Next") {
            check(pen.names() == setOf(".tiptoi.log"))
            check(volume.renameRequests.isEmpty())
            check(volume.deleteRequests == listOf(volume.created.single().id))
            "Done"
        }
        queue.cancel(install)
        release.countDown()
        await(idle)

        assertEquals(TransferState.CANCELED, queue.state.value.recent.single { it.id == install }.state)
        assertEquals(TransferState.COMPLETED, queue.state.value.recent.single { it.id == next }.state)
        assertNull(pen.bytes(entry.filename))
    }

    @Test fun cancelAllDiscardsWaitingItemsAndWaitsForActiveCleanup() {
        val (started, release, idle) = List(3) { CountDownLatch(1) }
        val transitions = mutableListOf<Boolean>()
        val queue = queue(idle, transitions)
        val partial = File(temporary.root, "download.part")
        queue.add("Working") {
            AudioTransfers.temporary(partial) {
                it.writeText("Temporary data")
                started.countDown()
                await(release)
                cancellation.checkCancelled()
            }
            "Done"
        }
        await(started)
        queue.add("Next") { error("Canceled item ran") }
        queue.add("Last") { error("Canceled item ran") }

        queue.cancelAll()
        assertTrue(queue.state.value.isBusy)
        assertTrue(queue.state.value.queued.isEmpty())
        release.countDown()
        await(idle)

        assertFalse(partial.exists())
        assertEquals(listOf(true, false), transitions)
        assertEquals(List(3) { TransferState.CANCELED }, queue.state.value.recent.map { it.state })
    }

    @Test fun failureCleansStagingAndReportsTerminalStateWithoutStoppingTheQueue() {
        val (started, release, idle) = List(3) { CountDownLatch(1) }
        val transitions = mutableListOf<Boolean>()
        val queue = queue(idle, transitions)
        val partial = File(temporary.root, "download.part")
        val failing = queue.add("Failing") {
            AudioTransfers.temporary(partial) {
                it.writeText("Temporary data")
                started.countDown()
                await(release)
                throw IOException("Read failed")
            }
            "Done"
        }
        await(started)
        val next = queue.add("Next") { check(!partial.exists()); "Done" }
        release.countDown()
        await(idle)

        assertEquals(listOf(true, true, false), transitions)
        assertEquals(TransferState.COMPLETED, queue.state.value.recent.single { it.id == next }.state)
        val failed = queue.state.value.recent.single { it.id == failing }
        assertEquals(TransferState.FAILED, failed.state)
        assertEquals("Read failed", failed.error)
    }

    @Test fun errorFailsTheItemAndTheQueueCanDrainAndRestart() {
        val (started, release, idle, idleAgain) = List(4) { CountDownLatch(1) }
        val transitions = mutableListOf<Boolean>()
        val queue = queue(idle, transitions)
        val failing = queue.add("Failing") {
            started.countDown()
            await(release)
            throw AssertionError("Transfer invariant failed")
        }
        await(started)
        val next = queue.add("Next") { "Done" }
        release.countDown()
        await(idle)

        assertFalse(queue.state.value.isBusy)
        assertNull(queue.state.value.active)
        assertEquals(listOf(true, true, false), transitions)
        assertEquals(TransferState.COMPLETED, queue.state.value.recent.single { it.id == next }.state)
        val failed = queue.state.value.recent.single { it.id == failing }
        assertEquals(TransferState.FAILED, failed.state)
        assertEquals("Transfer invariant failed", failed.error)

        queue.state.addListener { if (!it.isBusy) idleAgain.countDown() }
        val later = queue.add("Fresh request") { "Done" }
        await(idleAgain)
        assertEquals(TransferState.COMPLETED, queue.state.value.recent.single { it.id == later }.state)
    }

    @Test fun removingAnObserverStopsSnapshotDelivery() {
        val idle = CountDownLatch(1)
        val queue = queue(idle)
        var callbacks = 0
        val listener: (TransferQueueSnapshot) -> Unit = { callbacks++ }
        queue.state.addListener(listener)
        queue.state.removeListener(listener)
        queue.add("Unobserved") { "Done" }
        await(idle)
        assertEquals(0, callbacks)
    }

    @Test fun onFinishedReportsEachTerminalOutcomeOnceAndIsolatesCallbackErrors() {
        val (started, release, idle) = List(3) { CountDownLatch(1) }
        val finished = java.util.concurrent.CopyOnWriteArrayList<TransferItem>()
        val queue = TransferQueue(
            executor = worker,
            onActiveChanged = { running, _ -> if (!running) idle.countDown() },
            onFinished = { item ->
                finished.add(item)
                if (item.title == "Completed") error("observer failure must not stop draining")
            },
        )
        val completed = queue.enqueue("Install", "Auto.gme", "Completed", automatic = true) {
            started.countDown()
            await(release)
            "Done"
        }
        await(started)
        val queuedCancel = queue.enqueue("Install", "Queued.gme", "Queued") { error("should not run") }
        val failed = queue.enqueue("Download", "Bad.gme", "Failed") { error("network boom") }

        queue.cancel(queuedCancel)
        release.countDown()
        await(idle)

        assertEquals(3, finished.size)
        val byId = finished.associateBy { it.id }
        assertEquals(TransferState.COMPLETED, byId[completed]?.state)
        assertTrue(byId[completed]?.automatic == true)
        assertEquals(TransferState.CANCELED, byId[queuedCancel]?.state)
        assertEquals(TransferState.FAILED, byId[failed]?.state)
    }

    @Test fun reportsEachOutcomeBeforeStartingTheNextItemOrGoingIdle() {
        // Draining on the test thread makes the callback order observable without a race.
        var drain: Runnable? = null
        val events = mutableListOf<String>()
        val queue = TransferQueue(
            executor = { drain = it },
            onActiveChanged = { _, summary -> events.add(summary?.let { "active ${it.title}" } ?: "idle") },
            onFinished = { item ->
                events.add("finished ${item.title}")
                error("observer failure must not stop draining")
            },
        )
        queue.add("First") { "Done" }
        queue.add("Second") { error("network boom") }
        checkNotNull(drain).run()

        assertEquals(
            listOf("active First", "finished First", "active Second", "finished Second", "idle"),
            events,
        )
        assertFalse(queue.state.value.isBusy)
    }

    @Test fun aCancellationCanReportWhatItLeftBehind() {
        val ready = CountDownLatch(1)
        worker.execute { await(ready) }
        val idle = CountDownLatch(1)
        val queue = queue(idle)
        val plain = queue.add("Plain") { throw TransferCancelledException() }
        val explained = queue.add("Switch") { throw TransferCancelledException("Backup kept on this phone") }
        ready.countDown()
        await(idle)

        val byId = queue.state.value.recent.associateBy { it.id }
        assertEquals(TransferState.CANCELED, byId.getValue(plain).state)
        assertNull(byId.getValue(plain).error)
        assertEquals(TransferState.CANCELED, byId.getValue(explained).state)
        assertEquals("Backup kept on this phone", byId.getValue(explained).error)
    }

    private fun queue(idle: CountDownLatch, transitions: MutableList<Boolean> = mutableListOf()) =
        TransferQueue(worker) { running, summary ->
            check(running == (summary != null))
            transitions.add(running)
            if (!running) idle.countDown()
        }

    private fun TransferQueue.add(title: String, run: TransferTask.() -> String) =
        enqueue("Test", "$title.gme", title, run = run)

    private fun await(latch: CountDownLatch) {
        check(latch.await(5, TimeUnit.SECONDS)) { "Timed out waiting for the queue fixture" }
    }
}

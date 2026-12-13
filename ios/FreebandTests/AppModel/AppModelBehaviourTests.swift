import Foundation
import SwiftData
import Testing
@testable import Freeband

/// What `AppModel` does around a band session: settings it reads and writes, the commands it declines to
/// send without a key, the rows it stores as a session reports in, what a session's end sets going, and
/// deleting and merging bands. Nothing here opens Bluetooth: a band without a key is never started.
@MainActor
@Suite struct AppModelBehaviourTests {
    private typealias Rig = AppModelRig

    // MARK: - settings

    @Test func settingsAreReadAndWrittenThroughTheModelsDefaults() async throws {
        let rig = try await Rig()
        let first = rig.addBand(name: "Band A", mac: "AA:BB:CC:DD:00:01")
        let second = rig.addBand(name: "Band B", mac: "AA:BB:CC:DD:00:02")
        second.addedAt = first.addedAt.addingTimeInterval(60)
        try rig.context.save()

        #expect(rig.model.selectedBand()?.id == first.id, "the first band added, until one is picked")
        rig.defaults.set(second.id.uuidString, forKey: "selectedBand")
        #expect(rig.model.selectedBand()?.id == second.id)

        rig.model.setStayConnected(false)
        #expect(!rig.defaults.bool(forKey: AppModel.stayConnectedKey))
        rig.model.setShareLocation(false)
        #expect(!rig.defaults.bool(forKey: AppModel.shareLocationKey))
        rig.model.refreshSharedLocation()

        rig.defaults.set(true, forKey: AppModel.backgroundRefreshEnabledKey)  // the rig starts with it off
        #expect(BackgroundRefreshPolicy.isEnabled(rig.defaults))
        rig.model.setBackgroundRefreshSync(false)
        #expect(rig.defaults.object(forKey: AppModel.backgroundRefreshEnabledKey) as? Bool == false)
        #expect(!BackgroundRefreshPolicy.isEnabled(rig.defaults))
        #expect(rig.logText.contains("background refresh: pending request cancelled"))
        rig.model.scheduleBackgroundRefresh()
        #expect(!rig.logText.contains("background refresh: request"), "switched off: nothing is requested")
        // Switched on, the model asks BGTaskScheduler, which raises for a task the host app never registered.
    }

    @Test func holdIsOnlyOpenedForABandWithAKey() async throws {
        let rig = try await Rig()
        rig.defaults.set(true, forKey: AppModel.stayConnectedKey)

        rig.model.updateHold()
        #expect(rig.logText.contains("stay connected: no band"))

        let band = rig.addBand()
        try rig.context.save()
        rig.model.updateHold()
        #expect(rig.logText.contains("stay connected: no key for"))

        rig.defaults.set(false, forKey: AppModel.stayConnectedKey)
        rig.model.enterBackground()  // nothing is running and nothing is held: only the next refresh is requested
        #expect(rig.link.phase == .idle)
        #expect(rig.model.target(for: band) == nil)
        rig.vault.setBandKeys([Rig.key], for: band.id)
        #expect(rig.model.target(for: band)?.keys == [BandKey(hex: Rig.key).data])
    }

    @Test func backgroundSyncDueNeedsAnOldSyncAndAnOldAttempt() {
        let now = Date()
        let old = now.addingTimeInterval(-AppModel.backgroundSyncAfter - 1)
        #expect(AppModel.backgroundSyncDue(lastSync: nil, lastAttempt: .distantPast, now: now))
        #expect(AppModel.backgroundSyncDue(lastSync: old, lastAttempt: old, now: now))
        #expect(!AppModel.backgroundSyncDue(lastSync: now, lastAttempt: .distantPast, now: now), "synced a moment ago")
        #expect(!AppModel.backgroundSyncDue(lastSync: old, lastAttempt: now, now: now), "asked a moment ago")
    }

    @Test func backgroundSyncWaitsForOnboardingAndRunsOncePerWindow() async throws {
        let rig = try await Rig()
        rig.addBand()
        try rig.context.save()

        await rig.model.backgroundSync("before onboarding")
        #expect(!rig.logText.contains("background sync"), "not onboarded: nothing happens")

        rig.defaults.set(true, forKey: "onboarded")
        let now = Date()
        await rig.model.backgroundSync("first", now: now)  // the band has no key: the session never starts
        await rig.model.backgroundSync("again", now: now.addingTimeInterval(60))
        #expect(rig.logText.contains("background sync: first"))
        #expect(!rig.logText.contains("background sync: again"), "asked a minute ago")
        #expect(rig.model.syncBackgroundTask == .invalid, "the iOS background task is released")
    }

    // MARK: - commands without a key

    @Test func commandsToABandWithoutAKeyAreNotSent() async throws {
        let rig = try await Rig()
        let band = rig.addBand()
        try rig.context.save()

        rig.model.start(band, .sync)
        rig.model.notify(band, title: "Title", body: "Body")
        rig.model.findBand(band, start: true)
        rig.model.readMonitoring(band)
        rig.model.writeMonitoring(band, .heartRate, nil)
        rig.model.probeBindSelectedBand()
        rig.model.probeSelectedBand()
        rig.model.autoSyncIfNeeded(band, onboarded: true)
        await rig.model.syncAndWait(band)
        rig.model.stop()

        #expect(rig.link.phase == .idle, "no session started")
        #expect(try await Rig.eventually { rig.logText.contains("probe: done") })
    }

    @Test func monitoringSettingsAreKeptPerBandAndForgottenWithIt() async throws {
        let rig = try await Rig()
        let band = rig.addBand()
        rig.link.onMonitoring?(band.id, .heartRate, Data([1, 2]))

        #expect(rig.model.monitoring(band, .heartRate) == Data([1, 2]))
        #expect(rig.model.monitoring(band, .spo2) == nil)
        #expect(rig.defaults.dictionary(forKey: "monitoring")?.count == 1)

        #expect(rig.model.remove(band))
        #expect(rig.model.monitoring.isEmpty)
    }

    // MARK: - what a session reports

    @Test func samplesAndDeviceInfoAreStoredOnTheBand() async throws {
        let rig = try await Rig()
        let band = rig.addBand()
        try rig.context.save()

        rig.link.onSample?(band.id, .battery(80))
        rig.link.onSample?(band.id, SampleDraft(kind: "live", ts: Date(), steps: 12, heartRate: 70))
        rig.link.onDeviceInfo?(band.id, MiAuth.DeviceInfo(serial: "SN", firmware: "1.4.174", model: "M2116W1"))

        #expect(band.lastBattery == 80)
        #expect(band.firmware == "1.4.174")
        #expect(band.hardwareModel == "M2116W1")
        #expect(try rig.context.fetchCount(FetchDescriptor<Sample>()) == 2)
    }

    @Test func phoneLocationIsOnlySharedWhenAllowedAndKnown() async throws {
        let rig = try await Rig()
        #expect(rig.link.phoneLocation?() == nil, "sharing is off")
        rig.defaults.set(true, forKey: AppModel.shareLocationKey)
        #expect(rig.link.phoneLocation?() == nil, "no fix yet")
    }

    @Test func endOfASyncMarksTheBandAndReportsWhatWasParsed() async throws {
        let rig = try await Rig()
        let band = rig.addBand()
        try rig.context.save()
        for name in Rig.fileNames { try rig.receive(ActivityFixtureFiles.data(name), from: band) }
        #expect(try await Rig.eventually {
            try rig.context.fetch(FetchDescriptor<ActivityBlob>()).allSatisfy { $0.parseStatus == ParseStatus.parsed.rawValue }
        })

        rig.link.onFinish?(band.id, .complete)

        #expect(rig.model.calibration == nil, "no report before the session ends")
        #expect(try await Rig.eventually { rig.model.calibration != nil }, "the files this session parsed are reported")
        let report = try #require(rig.model.calibration)
        #expect(report.bandID == band.id.uuidString)
        #expect(report.outcome == "complete")
        #expect(report.files.count == Rig.fileNames.count)
        let exported = try #require(try rig.model.exportCalibration())
        #expect(FileManager.default.fileExists(atPath: exported.path))
        try FileManager.default.removeItem(at: exported)
        rig.model.setCalibration(nil)
    }

    @Test func aFailedSessionStillParsesWhatArrived() async throws {
        let rig = try await Rig()
        let band = rig.addBand()
        try rig.context.save()
        try rig.receive(ActivityFixtureFiles.data("daily details v4"), from: band)

        rig.link.onFinish?(band.id, .failed(.notFound))

        #expect(try await Rig.eventually { try rig.blob(band, ActivityFixtureFiles.data("daily details v4"))?.parseStatus == "parsed" })
        #expect(band.lastSyncAt == nil, "only a complete sync moves lastSyncAt")
        rig.model.setCalibration(nil)
    }

    @Test func sleepWriteBackIsMarkedDoneOnlyWhenItsSessionCompleted() async throws {
        let rig = try await Rig()
        let band = rig.addBand()
        rig.model.sleepWriteBack = (band.id, 1_700_000_000)

        rig.link.onFinish?(band.id, .partial("band went away"))
        #expect(rig.defaults.double(forKey: "sleepToBandWake.\(band.id.uuidString)") == 0)

        rig.model.sleepWriteBack = (band.id, 1_700_000_000)
        rig.link.onFinish?(band.id, .complete)
        #expect(rig.defaults.double(forKey: "sleepToBandWake.\(band.id.uuidString)") == 1_700_000_000)
        #expect(rig.model.sleepWriteBack == nil)
    }

    @Test func tonightsSleepGoesToTheBandOnceWhenTurnedOn() async throws {
        let rig = try await Rig()
        let band = rig.addBand()
        try rig.context.save()
        try rig.receive(ActivityFixtureFiles.data("sleep details v5 (SUMMARY)"), from: band)
        #expect(try await Rig.eventually { try rig.context.fetchCount(FetchDescriptor<SleepRecord>()) > 0 })
        let night = try #require(try rig.context.fetch(FetchDescriptor<SleepRecord>()).first { !$0.isNap })
        night.dayIndex = DayKey.current(Date()).index  // the fixture's night, made tonight's
        try rig.context.save()

        rig.model.writeBackSleep(band.id)
        #expect(!rig.logText.contains("sleep summary"), "off by default")

        rig.defaults.set(true, forKey: AppModel.sleepToBandKey)
        rig.model.writeBackSleep(band.id)
        #expect(try await Rig.eventually { rig.logText.contains("sleep summary → band") })
        #expect(rig.model.sleepWriteBack?.bandID == band.id)
    }

    // MARK: - days

    @Test func hourlyStepsAndDayStepsComeFromTheStoredMinuteDay() async throws {
        let rig = try await Rig()
        let band = rig.addBand()
        try rig.context.save()
        let today = Date()
        try rig.receive(ActivityFixtureFiles.shifted(ActivityFixtureFiles.data("daily details v4"), toDayOf: today), from: band)
        #expect(try await Rig.eventually { try rig.context.fetchCount(FetchDescriptor<MinuteDay>()) > 0 })

        // The file's day is the band's local day; ask for the same day on the phone.
        let stored = try #require(try rig.context.fetch(FetchDescriptor<MinuteDay>()).first)
        let day = DayKey(index: stored.dayIndex).start(offsetMinutes: TimeZone.current.secondsFromGMT()/60).addingTimeInterval(12 * 3600)
        let hours = rig.model.hourlySteps(bandID: band.id, day: day, live: [])
        #expect(hours.count == 24)
        let steps = stored.series.steps.compactMap { $0 }.reduce(0, +)
        #expect(hours.reduce(0, +) <= steps, "never more than the file holds")
        // A day without a file: the rise between live readings, spread over the hours between them.
        let quiet = day.addingTimeInterval(-40 * 86_400)
        let readings = [(ts: quiet.addingTimeInterval(-3 * 3600), steps: 100), (ts: quiet, steps: 400)]
        let noFile = rig.model.hourlySteps(bandID: band.id, day: quiet, live: readings)
        #expect(noFile.count == 24)
        #expect(noFile.reduce(0, +) > 0, "the live readings fill the hours")
        #expect(rig.model.hourlySteps(bandID: band.id, day: quiet, live: []).reduce(0, +) == 0)
        _ = rig.model.daySteps(bandID: band.id, day: day)
        rig.model.refreshDay()
    }

    // MARK: - deleting and merging

    @Test func removingABandDeletesWhatWasStoredForIt() async throws {
        let rig = try await Rig()
        let band = rig.addBand()
        let other = rig.addBand(name: "Other", mac: "AA:BB:CC:DD:00:09")
        let file = try ActivityFixtureFiles.data("daily details v4")
        try ActivityFixtureFiles.store(file, band: band.id, in: rig.context)
        try ActivityFixtureFiles.store(file, band: other.id, in: rig.context)
        rig.vault.setBandKeys([Rig.key], for: band.id)
        rig.vault.setBandKeys([Rig.otherKey], for: other.id)

        #expect(rig.model.remove(band))

        #expect(rig.vault.bandKeys(band.id).isEmpty)
        #expect(rig.vault.bandKeys(other.id) == [Rig.otherKey], "the other band keeps its key")
        #expect(try rig.blob(band, file) == nil)
        #expect(try rig.blob(other, file) != nil)
        #expect(try rig.context.fetchCount(FetchDescriptor<Band>()) == 1)
        #expect(rig.model.dataDeletionError == nil)
    }

    @Test func deletingAllDataKeepsBandsAndKeys() async throws {
        let rig = try await Rig()
        let band = rig.addBand()
        rig.vault.setBandKeys([Rig.key], for: band.id)
        try ActivityFixtureFiles.store(ActivityFixtureFiles.data("daily details v4"), band: band.id, in: rig.context)
        rig.link.onSample?(band.id, .battery(50))

        rig.model.deleteAllData()

        #expect(try rig.context.fetchCount(FetchDescriptor<ActivityBlob>()) == 0)
        #expect(try rig.context.fetchCount(FetchDescriptor<Sample>()) == 0)
        #expect(try rig.context.fetchCount(FetchDescriptor<Band>()) == 1)
        #expect(rig.vault.bandKeys(band.id) == [Rig.key])
        #expect(rig.model.calibration == nil)
    }

    @Test func mergingDuplicatesMovesFilesAndTheSelection() async throws {
        let rig = try await Rig()
        let first = rig.addBand(name: "Band 10")
        let second = rig.addBand(name: "Xiaomi Smart Band 10 Pro 5E6F")
        second.addedAt = first.addedAt.addingTimeInterval(60)
        let file = try ActivityFixtureFiles.data("daily details v4")
        try ActivityFixtureFiles.store(file, band: second.id, in: rig.context)
        rig.link.onSample?(second.id, .battery(60))
        rig.defaults.set(second.id.uuidString, forKey: "selectedBand")
        rig.vault.setBandKeys([Rig.otherKey], for: second.id)

        rig.model.mergeDuplicateBands()

        #expect(try rig.context.fetchCount(FetchDescriptor<Band>()) == 1)
        #expect(try rig.blob(first, file) != nil, "the file moved to the band that stays")
        #expect(try rig.context.fetch(FetchDescriptor<Sample>()).allSatisfy { $0.bandID == first.id })
        #expect(rig.defaults.string(forKey: "selectedBand") == first.id.uuidString)
        #expect(first.name == "Xiaomi Smart Band 10 Pro 5E6F", "the Pro name wins")
        #expect(rig.vault.bandKeys(first.id) == [Rig.otherKey])
    }
}

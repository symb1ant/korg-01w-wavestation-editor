// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation
import Testing
@testable import Korg01WEditor
import SynthEngine

/// The message line shows the most important message. Every banner the app used to stack is covered.
struct MessageQueueTests {
    private func ids(_ s: MessageSnapshot) -> [String] { MessageQueue.messages(for: s).map(\.id) }
    private func first(_ s: MessageSnapshot) -> LineMessage? { MessageQueue.messages(for: s).first }
    private func titles(_ message: LineMessage?) -> [String] { message?.actions.map(\.title) ?? [] }

    // MARK: Each old banner

    @Test func nothingToSayShowsNothing() {
        #expect(MessageQueue.messages(for: MessageSnapshot()).isEmpty)
        #expect(MessageQueue.visible([]).shown == nil && MessageQueue.visible([]).more == 0)
    }

    @Test func noInterfaceSaysNothingInTheMessageLineBecauseTheConnectionModuleDoesIt() {
        #expect(MessageQueue.messages(for: MessageSnapshot()).isEmpty)
        #expect(ConnectionDisplay.make(status: .idle, interfaceName: nil).needsSetup)
        #expect(!ConnectionDisplay.make(status: .connecting, interfaceName: nil).needsSetup)
    }

    @Test func aSilentSynthIsAnError() {
        let m = first(MessageSnapshot(isOnline: false))
        #expect(m?.severity == .error)
        #expect(m?.text.contains("stopped responding") == true && m?.actions.isEmpty == true)
    }

    @Test func notBeingInSequencerModeWarnsWithoutAButton() {
        let m = first(MessageSnapshot(modeName: "Combination", modeIsSequencer: false))
        #expect(m?.severity == .warning && m?.text.contains("Combination") == true)
        #expect(m?.actions.isEmpty == true, "the song pages switch the mode themselves")
        #expect(first(MessageSnapshot(modeName: "Sequencer", modeIsSequencer: true)) == nil)
        #expect(first(MessageSnapshot(modeName: nil, modeIsSequencer: false)) == nil, "no mode known, nothing to say")
    }

    @Test func aFreshlyStartedSynthOffersTheLastSetup() {
        let m = first(MessageSnapshot(restoreOfferName: "Studio Template"))
        #expect(m?.severity == .prompt && m?.text.contains("Studio Template") == true)
        #expect(m?.actions.map(\.action) == [.restore, .dismissRestore])
        #expect(m?.actions.first?.isEnabled == true)
        let blocked = first(MessageSnapshot(restoreOfferName: "X", canSendSetup: false, sendSetupDisabledReason: "A setup is already being sent."))
        #expect(blocked?.actions.first?.isEnabled == false && blocked?.actions.first?.help == "A setup is already being sent.")
    }

    @Test func theProgramNamesOfferHasThreeChoices() {
        let m = first(MessageSnapshot(shouldOfferProgramNames: true))
        #expect(m?.severity == .prompt)
        #expect(m?.actions.map(\.action) == [.readProgramNames, .importProgramNames, .dismissProgramNamesOffer])
    }

    @Test func readingProgramDataShowsProgressAndStopWaiting() {
        let waiting = first(MessageSnapshot(programRead: .reading, programReadProgress: 0))
        #expect(waiting?.severity == .progress && waiting?.progress == 0)
        #expect(waiting?.subtext == "Waiting for the synth to start sending…")
        #expect(titles(waiting) == ["Stop Waiting"])

        let half = first(MessageSnapshot(programRead: .reading, programReadProgress: MessageSnapshot.programDataSize / 2))
        #expect(half.flatMap(\.progress).map { abs($0 - 0.5) < 0.01 } == true)
        #expect(half?.subtext?.hasPrefix("Received ") == true)

        let over = first(MessageSnapshot(programRead: .reading, programReadProgress: MessageSnapshot.programDataSize * 2))
        #expect(over?.progress == 1, "never more than full")
    }

    @Test func aFinishedOrFailedProgramReadCanBeDismissed() {
        let done = first(MessageSnapshot(programRead: .done))
        #expect(done?.severity == .success && done?.text == "Program data read." && done?.fades == true)
        #expect(done?.actions.map(\.action) == [.dismissProgramRead])
        let failed = first(MessageSnapshot(programRead: .failed("The synth didn't answer.")))
        #expect(failed?.severity == .error && failed?.text == "The synth didn't answer." && failed?.fades == false)
    }

    @Test func sendingSaysItIsChecking() {
        let normal = first(MessageSnapshot(write: .writing))
        #expect(normal?.text == "Sending the setup to the synth and checking it…" && normal?.severity == .progress)
        #expect(titles(normal) == ["Stop Waiting"] && normal?.actions.first?.action == .cancelWrite)
    }

    @Test func aVerifiedSendOffersTheBackupOnlyWhenThereIsOne() {
        let with = first(MessageSnapshot(write: .verified(Date()), hasBackup: true))
        #expect(with?.severity == .success && with?.fades == true && with?.text == "Setup sent and checked. The synth now matches.")
        #expect(with?.actions.map(\.action) == [.showBackup, .dismissWrite])
        let without = first(MessageSnapshot(write: .verified(Date()), hasBackup: false))
        #expect(without?.actions.map(\.action) == [.dismissWrite])
    }

    @Test func aMismatchKeepsTheDifferencesReadable() {
        let m = first(MessageSnapshot(write: .mismatch(["song 0 track 1 program", "song 0 track 2 program"])))
        #expect(m?.severity == .warning && m?.fades == false)
        #expect(m?.detail == "Differences: song 0 track 1 program, song 0 track 2 program.")
        #expect(m?.actions.map(\.action) == [.showDetails, .dismissWrite])
    }

    @Test func aFailedSendShowsTheReasonAndStays() {
        let m = first(MessageSnapshot(write: .failed("The synth refused the setup. Its memory may be protected.")))
        #expect(m?.severity == .error && m?.fades == false)
        #expect(m?.text == "The synth refused the setup. Its memory may be protected.")
        #expect(m?.actions.map(\.action) == [.dismissWrite])
    }

    @Test func aFailedRefreshIsAWarning() {
        let m = first(MessageSnapshot(refresh: .failed("No reply.")))
        #expect(m?.severity == .warning && m?.text == "No reply." && m?.actions.map(\.action) == [.dismissRefresh])
    }

    @Test func afterARefreshTheSongHintShowsWhenNothingElseDoes() {
        let m = first(MessageSnapshot(refresh: .done, songIndex: 2, songName: "Sample Song"))
        #expect(m?.severity == .hint && m?.text == "Showing song 2, “Sample Song”. Select the same song on the synth.")
        #expect(first(MessageSnapshot(refresh: .idle, songIndex: 2, songName: "Sample Song")) == nil)
        #expect(first(MessageSnapshot(refresh: .done, songName: nil)) == nil)
    }

    // MARK: Order and "+N"

    @Test func theMostImportantMessageComesFirst() {
        let everything = MessageSnapshot(
            isOnline: false, modeName: "Global", modeIsSequencer: false,
            restoreOfferName: "X", shouldOfferProgramNames: true, programRead: .reading, programReadProgress: 100,
            write: .verified(Date()), hasBackup: true, refresh: .done, songIndex: 0, songName: "S")
        let order = MessageQueue.messages(for: everything).map(\.severity)
        #expect(order == order.sorted(), "errors, warnings, progress, prompts, successes, then hints")
        #expect(order.first == .error && order.last == .hint)
        #expect(Set(order).count == 6, "every severity is represented")
    }

    @Test func anErrorBeatsAWarningBeatsProgressBeatsAPromptBeatsSuccess() {
        var s = MessageSnapshot(write: .verified(Date()))
        #expect(first(s)?.severity == .success)
        s.restoreOfferName = "X"
        #expect(first(s)?.severity == .prompt)
        s.programRead = .reading
        #expect(first(s)?.severity == .progress)
        s.refresh = .failed("No reply.")
        #expect(first(s)?.severity == .warning)
        s.isOnline = false
        #expect(first(s)?.severity == .error)
    }

    @Test func progressOutranksAnOfferSoStopWaitingIsNeverHidden() {
        let s = MessageSnapshot(shouldOfferProgramNames: true, write: .writing)
        let m = first(s)
        #expect(m?.id == "write" && m?.actions.map(\.action) == [.cancelWrite])
    }

    @Test func equalSeveritiesKeepTheOldBannerOrder() {
        let s = MessageSnapshot(restoreOfferName: "X", shouldOfferProgramNames: true)
        #expect(ids(s) == ["restore", "names-offer"])
    }

    @Test func theLineCountsTheOthersWaiting() {
        let three = MessageSnapshot(isOnline: false, restoreOfferName: "X", write: .verified(Date()))
        let all = MessageQueue.messages(for: three)
        #expect(all.count == 3)
        let (shown, more) = MessageQueue.visible(all)
        #expect(shown?.id == "offline" && more == 2)
        #expect(MessageQueue.visible(Array(all.prefix(1))).more == 0)
    }

    @Test func onlySuccessesFade() {
        let all = MessageQueue.messages(for: MessageSnapshot(
            isOnline: false, modeName: "Global", modeIsSequencer: false,
            restoreOfferName: "X", shouldOfferProgramNames: true, programRead: .reading,
            write: .mismatch(["a"]), refresh: .done, songIndex: 0, songName: "S"))
        #expect(all.allSatisfy { !$0.fades }, "errors, warnings, progress, prompts and hints stay until dealt with")
        #expect(first(MessageSnapshot(write: .verified(Date())))?.fades == true)
    }

    // MARK: Every old action is still reachable

    @Test func everyActionTheOldBannersHadCanStillBeReached() {
        let snapshots: [MessageSnapshot] = [
            MessageSnapshot(modeName: "Global", modeIsSequencer: false),
            MessageSnapshot(restoreOfferName: "X"), MessageSnapshot(shouldOfferProgramNames: true),
            MessageSnapshot(programRead: .reading), MessageSnapshot(programRead: .done), MessageSnapshot(programRead: .failed("x")),
            MessageSnapshot(write: .writing), MessageSnapshot(write: .verified(Date()), hasBackup: true),
            MessageSnapshot(write: .mismatch(["a"])), MessageSnapshot(write: .failed("x")),
            MessageSnapshot(refresh: .failed("x")),
        ]
        let reachable = Set(snapshots.flatMap { MessageQueue.messages(for: $0).flatMap(\.actions).map(\.action) })
        let expected: Set<MessageAction> = [.restore, .dismissRestore, .readProgramNames,
                                            .importProgramNames, .dismissProgramNamesOffer, .cancelProgramRead, .dismissProgramRead,
                                            .cancelWrite, .dismissWrite, .showBackup, .showDetails, .dismissRefresh]
        #expect(reachable == expected)
    }
}

import ShadesCore
@testable import ShadesT3
import XCTest

final class T3WireTests: XCTestCase {
    private func exit(_ frame: String) throws -> T3Wire.Exit<T3Wire.TurnItemResult> {
        let frames = try T3Wire.frames(T3Wire.ExitFrame<T3Wire.TurnItemResult>.self, in: Data(frame.utf8))
        return try XCTUnwrap(frames.first?.exit)
    }

    private func decoded(_ data: Data) throws -> [String: Any] {
        try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    func testCodexEffortUsesReasoningEffort() {
        let selection = T3Wire.ModelSelection(ModelChoice(provider: "codex", model: "gpt-6.1-sol", effort: "medium"))
        XCTAssertEqual(selection.instanceId, "codex")
        XCTAssertEqual(selection.model, "gpt-6.1-sol")
        XCTAssertEqual(selection.options, [.init(id: "reasoningEffort", value: .text("medium"))])
    }

    func testClaudeEffortUsesEffort() {
        let selection = T3Wire.ModelSelection(.frontier)
        XCTAssertEqual(selection.instanceId, "claudeAgent")
        XCTAssertEqual(selection.options, [.init(id: "effort", value: .text("xhigh"))])
    }

    func testAntigravityEffortUsesThinkingLevel() {
        let selection = T3Wire.ModelSelection(.fallback)
        XCTAssertEqual(selection.instanceId, "antigravity")
        XCTAssertEqual(selection.model, "gemini-4-neon")
        XCTAssertEqual(selection.options, [.init(id: "thinking_level", value: .text("high"))])
        let newer = T3Wire.ModelSelection(.fallback, effortOptionID: "thought_level")
        XCTAssertEqual(newer.options, [.init(id: "thought_level", value: .text("high"))])
    }

    func testAntigravityEffortOptionIDDependsOnServerVersion() throws {
        func optionID(_ version: String) throws -> String? {
            let json = #"{"environmentId":"e","serverVersion":"\#(version)","orchestrationProtocolVersion":2}"#
            return try T3Wire.decoder().decode(T3Wire.Environment.self, from: Data(json.utf8)).antigravityEffortOptionID
        }
        XCTAssertEqual(try optionID("0.1.6"), "thinking_level")
        XCTAssertEqual(try optionID("0.1.12"), "thinking_level")
        XCTAssertEqual(try optionID("0.1.13"), "thought_level")
        XCTAssertEqual(try optionID("0.1.13-beta.1"), "thought_level")
        XCTAssertEqual(try optionID("0.2.0"), "thought_level")
        XCTAssertEqual(try optionID("1.0.0"), "thought_level")
        XCTAssertNil(try optionID("dev"))
    }

    func testSelectedModelReadsEffortAndOptionID() throws {
        let cases: [(String, String, String)] = [
            (#"{"instanceId":"claudeAgent","model":"claude-opus-5-5","options":[{"id":"fastMode","value":true},{"id":"effort","value":"xhigh"}]}"#, "effort", "xhigh"),
            (#"{"instanceId":"codex","model":"gpt-6.1-sol","options":[{"id":"reasoningEffort","value":"medium"}]}"#, "reasoningEffort", "medium"),
            (#"{"instanceId":"antigravity","model":"gemini-4-neon","options":[{"id":"thinking_level","value":"high"}]}"#, "thinking_level", "high"),
            (#"{"instanceId":"antigravity","model":"gemini-4-neon","options":[{"id":"thought_level","value":"xhigh"}]}"#, "thought_level", "xhigh"),
        ]
        for (json, id, value) in cases {
            let decoded = try T3Wire.decoder().decode(T3Wire.ThreadShell.SelectedModel.self, from: Data(json.utf8))
            XCTAssertEqual(decoded.effortOption?.id, id)
            XCTAssertEqual(decoded.effort, value)
        }
    }

    func testSupportedEffortOptionIDParsesRejectionMessage() {
        XCTAssertEqual(
            T3Wire.ModelSelection.supportedEffortOptionID(in: "Unsupported option 'effort' for antigravity/gemini-4-neon (supported options: thought_level)"),
            "thought_level"
        )
        XCTAssertEqual(
            T3Wire.ModelSelection.supportedEffortOptionID(in: "Bad option (supported options: fastMode, thinking_level)"),
            "thinking_level"
        )
        XCTAssertNil(T3Wire.ModelSelection.supportedEffortOptionID(in: "Thread is busy"))
    }

    func testNoEffortSendsNoOptions() {
        let selection = T3Wire.ModelSelection(ModelChoice(provider: "codex", model: "m", effort: ""))
        XCTAssertNil(selection.options)
    }

    func testRequestFrame() throws {
        let frame = T3Wire.request(id: "9", method: T3Wire.Method.dispatchCommand, payload: T3Wire.encode(T3Wire.ArchiveThread(commandId: "c", threadId: "t")))
        let json = try decoded(frame)
        XCTAssertEqual(json["_tag"] as? String, "Request")
        XCTAssertEqual(json["id"] as? String, "9")
        XCTAssertEqual(json["tag"] as? String, "orchestration.dispatchCommand")
        XCTAssertEqual((json["headers"] as? [Any])?.count, 0)
        let payload = try XCTUnwrap(json["payload"] as? [String: String])
        XCTAssertEqual(payload, ["type": "thread.archive", "commandId": "c", "threadId": "t"])
    }

    func testAckAndInterruptFrames() throws {
        XCTAssertEqual(try decoded(T3Wire.ack(requestID: "3")) as? [String: String], ["_tag": "Ack", "requestId": "3"])
        XCTAssertEqual(try decoded(T3Wire.interrupt(requestID: "3")) as? [String: String], ["_tag": "Interrupt", "requestId": "3"])
    }

    func testLaunchPayload() throws {
        let launch = T3Wire.LaunchThread(
            commandId: "c",
            threadId: "t",
            projectId: "p",
            title: "Title",
            generateTitle: false,
            modelSelection: .init(.frontier),
            runtimeMode: RuntimeMode.approvalRequired.rawValue,
            initialMessage: .init(messageId: "m", text: "hi", attachments: [
                .init(type: "image", id: "a", name: "s.png", mimeType: "image/png", sizeBytes: 3),
                .init(type: "file", id: "b", name: "clip.mp4", mimeType: "video/mp4", sizeBytes: 1200),
            ])
        )
        let json = try decoded(T3Wire.encode(launch))
        XCTAssertEqual(json["runtimeMode"] as? String, "approval-required")
        XCTAssertEqual(json["interactionMode"] as? String, "default")
        XCTAssertEqual((json["workspaceStrategy"] as? [String: String])?["type"], "root")
        let message = try XCTUnwrap(json["initialMessage"] as? [String: Any])
        let attachments = try XCTUnwrap(message["attachments"] as? [[String: Any]])
        XCTAssertEqual(attachments.count, 2)
        XCTAssertEqual(attachments[0]["type"] as? String, "image")
        XCTAssertEqual(attachments[0]["id"] as? String, "a")
        XCTAssertEqual(attachments[0]["sizeBytes"] as? Int, 3)
        XCTAssertEqual(attachments[1]["type"] as? String, "file")
        XCTAssertEqual(attachments[1]["id"] as? String, "b")
        XCTAssertEqual(attachments[1]["mimeType"] as? String, "video/mp4")
        XCTAssertEqual(attachments[1]["sizeBytes"] as? Int, 1200)
    }

    func testAttachmentKindRoutesImagesAndFilesAndPreservesMimeType() throws {
        XCTAssertEqual(T3Wire.attachmentKind(for: "image/png"), "image")
        XCTAssertEqual(T3Wire.attachmentKind(for: "image/jpeg"), "image")
        XCTAssertEqual(T3Wire.attachmentKind(for: "video/mp4"), "file")
        XCTAssertEqual(T3Wire.attachmentKind(for: "application/pdf"), "file")
        XCTAssertEqual(T3Wire.attachmentKind(for: "text/plain"), "file")

        let item = try turnItem(#"{"id":"u","type":"user_message","status":"completed","runId":"r","text":"Look\n\n<screen>\nDropped onto the cat instead of a look at the screen: shot.png\nDropped onto the cat instead of a look at the screen: clip.mp4\n</screen>","attachments":[{"type":"image","id":"i1","name":"shot.png","mimeType":"image/png","sizeBytes":2048},{"type":"file","id":"f1","name":"clip.mp4","mimeType":"video/mp4","sizeBytes":9001}]}"#)
        let files = T3Wire.files(of: item)
        XCTAssertEqual(files.map(\.name), ["shot.png", "clip.mp4"])
        XCTAssertEqual(files.map(\.attachmentID), ["i1", "f1"])
        XCTAssertEqual(files.map(\.mimeType), ["image/png", "video/mp4"])
        XCTAssertEqual(files.map(\.byteCount), [2048, 9001])
        XCTAssertEqual(files.map(\.isImage), [true, false])
        XCTAssertEqual(files.map(\.isVideo), [false, true])
    }

    func testT3NativeAttachmentsArePreservedAndAutomaticScreenCapturesStayHidden() throws {
        let native = try turnItem(#"{"id":"u1","type":"user_message","status":"completed","runId":"r1","text":"Please inspect these","attachments":[{"type":"file","id":"a-json","name":"config.json","mimeType":"application/json","sizeBytes":512},{"type":"file","id":"a-md","name":"notes.md","mimeType":"text/markdown","sizeBytes":1024},{"type":"image","id":"a-img","name":"diagram.png","mimeType":"image/png","sizeBytes":4096}]}"#)
        let nativeFiles = T3Wire.files(of: native)
        XCTAssertEqual(nativeFiles.map(\.name), ["config.json", "notes.md", "diagram.png"])
        XCTAssertEqual(nativeFiles.map(\.attachmentID), ["a-json", "a-md", "a-img"])
        XCTAssertEqual(nativeFiles.map(\.byteCount), [512, 1024, 4096])
        XCTAssertEqual(nativeFiles.map(\.isImage), [false, false, true])

        let attachmentOnly = try turnItem(#"{"id":"u2","type":"user_message","status":"completed","runId":"r2","text":"\#(T3Wire.attachmentsOnly)","attachments":[{"type":"file","id":"a-pdf","name":"spec.pdf","mimeType":"application/pdf","sizeBytes":12000}]}"#)
        let exchanges = T3Transcript.transcript(in: [attachmentOnly], runs: [], plans: [], sender: { $0 }).exchanges
        XCTAssertEqual(exchanges.count, 1)
        XCTAssertNil(exchanges[0].ask)
        XCTAssertEqual(exchanges[0].files.map(\.attachmentID), ["a-pdf"])

        let automaticScreen = try turnItem(#"{"id":"u3","type":"user_message","status":"completed","runId":"r3","text":"What is this?\n\n<screen>\nApp: Safari\nWindow: Pricing\n</screen>","attachments":[{"type":"image","id":"screen-1","name":"screen.jpg","mimeType":"image/jpeg","sizeBytes":80000}]}"#)
        XCTAssertTrue(T3Wire.files(of: automaticScreen).isEmpty, "automatic Shades screen captures must stay hidden")

        let backtickMention = try turnItem(#"{"id":"u4","type":"user_message","status":"completed","runId":"r4","text":"Check why `<screen>` appears in this file","attachments":[{"type":"file","id":"a-swift","name":"Prompts.swift","mimeType":"text/plain","sizeBytes":900}]}"#)
        XCTAssertEqual(T3Wire.files(of: backtickMention).map(\.attachmentID), ["a-swift"])
    }

    func testFollowUpGetsItsOwnRun() throws {
        let message = T3Wire.DispatchMessage(commandId: "c", threadId: "t", messageId: "m", text: "hi", attachments: [], modelSelection: .init(.quick))
        let json = try decoded(T3Wire.encode(message))
        XCTAssertEqual(json["type"] as? String, "message.dispatch")
        XCTAssertEqual((json["dispatchMode"] as? [String: String])?["type"], "start_immediately")
        XCTAssertNil(json["deliveryIntent"], "A delivery intent could steer a run already going")
    }

    func testASteerJoinsTheRunThatsGoing() throws {
        let message = T3Wire.DispatchMessage(commandId: "c", threadId: "t", messageId: "m", text: "hi", attachments: [], modelSelection: nil, deliveryIntent: "steer")
        let json = try decoded(T3Wire.encode(message))
        XCTAssertEqual(json["deliveryIntent"] as? String, "steer")
        XCTAssertEqual((json["dispatchMode"] as? [String: String])?["type"], "start_immediately")
        XCTAssertNil(json["modelSelection"], "the thread keeps its own model")
    }

    func testCarryingOnIsTiedToTheStoppedRunAndAskingAgainIsTheSameCommand() throws {
        func carryOn() throws -> [String: Any] {
            let id = T3Wire.carryOnID(after: "run-1")
            return try decoded(T3Wire.encode(T3Wire.DispatchMessage(commandId: id, threadId: "t", messageId: id, text: Prompts.carryOn(for: ["/k/builder"]), attachments: [], modelSelection: .init(.fallback), manualContinuationOfRunId: "run-1", createdBy: "agent")))
        }
        let json = try carryOn()
        XCTAssertEqual(json["manualContinuationOfRunId"] as? String, "run-1", "T3 takes it only while that run is the thread's last")
        XCTAssertEqual((json["dispatchMode"] as? [String: String])?["type"], "start_immediately", "T3 takes a continuation no other way")
        XCTAssertEqual((json["modelSelection"] as? [String: Any])?["instanceId"] as? String, "antigravity")
        XCTAssertEqual(json["commandId"] as? String, try carryOn()["commandId"] as? String, "T3 runs one command ID once")
        XCTAssertEqual(T3Wire.runCarriedOn(by: json["messageId"] as? String), "run-1")
        XCTAssertNil(json["runtimeMode"], "the thread stays in the mode it's in")
        XCTAssertEqual(json["createdBy"] as? String, "agent", "T3 counts a user's message as your own words, and none of it is")
    }

    func testTheModelARunHadGoesBackWithEveryOptionItHad() throws {
        let had = #"{"instanceId":"claudeAgent","model":"claude-opus-5-5","options":[{"id":"effort","value":"xhigh"},{"id":"fastMode","value":true},{"id":"contextWindow","value":"1m"}]}"#
        let run = try T3Wire.decoder().decode(T3Wire.Run.self, from: Data(#"{"id":"r","userMessageId":"m","status":"failed","modelSelection":\#(had)}"#.utf8))
        let back = T3Wire.SwitchModel(commandId: "c", threadId: "t", modelSelection: try XCTUnwrap(run.modelSelection?.value))
        let sent = try XCTUnwrap(try decoded(T3Wire.encode(back))["modelSelection"] as? NSDictionary)
        XCTAssertEqual(sent, try JSONSerialization.jsonObject(with: Data(had.utf8)) as? NSDictionary)
    }

    func testAThreadIsWorkingOnlyWhileARunIsGoing() throws {
        for (status, works) in [("preparing", true), ("starting", true), ("running", true), ("waiting", true), ("queued", false), ("completed", false), ("failed", false), ("interrupted", false), ("cancelled", false)] {
            let runs = #"[{"id":"r1","userMessageId":"m1","status":"completed"},{"id":"r2","userMessageId":"m2","status":"\#(status)"}]"#
            XCTAssertEqual(try projection(createdBy: nil, runs: runs).isWorking, works, status)
        }
    }

    func testARunTheLimitStoppedHasNoLastWordsAndTheOneThatCarriedItOnHasItsOwn() throws {
        let json = #"""
        {"thread":{"title":"Work"},
         "runs":[{"id":"r1","userMessageId":"m1","status":"failed","ordinal":1},{"id":"r2","userMessageId":"shades-carry-on:r1","status":"completed","ordinal":2}],
         "turnItems":[
          {"id":"a1","type":"assistant_message","status":"completed","runId":"r1","text":"Asking, then stopped","startedAt":"2026-12-01T20:00:00.000Z"},
          {"id":"a2","type":"assistant_message","status":"completed","runId":"r2","text":"Asking","startedAt":"2026-12-01T20:05:00.000Z"}]}
        """#
        let projection = try T3Wire.decoder().decode(T3Wire.Projection.self, from: Data(json.utf8))
        XCTAssertEqual(T3Wire.endedRuns(in: projection), [EndedRun(id: "r1", report: nil, endedAt: nil), EndedRun(id: "r2", report: "Asking", endedAt: nil)], "what it asked you for would become two cards")
    }

    func testMessagesGoOutAsTheUser() throws {
        let message = T3Wire.DispatchMessage(commandId: "c", threadId: "t", messageId: "m", text: "hi", attachments: [], modelSelection: nil)
        XCTAssertEqual(try decoded(T3Wire.encode(message))["createdBy"] as? String, "user")

        let relay = T3Wire.DispatchMessage(commandId: "c", threadId: "t", messageId: T3Wire.relayID(), text: "---\nThe Kitty Litter wrote this: Thread w finished.", attachments: [], modelSelection: nil, createdBy: "agent")
        let relayJSON = try decoded(T3Wire.encode(relay))
        XCTAssertEqual(relayJSON["createdBy"] as? String, "agent")
        XCTAssertTrue(T3Wire.isRelay(relayJSON["messageId"] as? String))

        let worker = AgentThread(id: "worker-1", title: "Worker", projectTitle: nil, status: .completed, model: "m", updatedAt: Date())
        let relayText = Prompts.launchedReport("Done.", of: worker)
        let encodedText = String(decoding: try JSONEncoder().encode(relayText), as: UTF8.self)
        let legitimateRelay = try turnItem(#"{"id":"r1","type":"user_message","status":"completed","runId":"run-1","messageId":"shades-relay:abc","createdBy":"agent","text":\#(encodedText),"startedAt":"2026-11-05T04:00:00.000Z"}"#)
        let spoofedRelay = try turnItem(#"{"id":"r2","type":"user_message","status":"completed","runId":"run-2","messageId":"shades-relay:def","createdBy":"agent","senderThreadId":"other","text":\#(encodedText),"startedAt":"2026-11-05T04:01:00.000Z"}"#)
        let exchanges = T3Transcript.transcript(in: [legitimateRelay, spoofedRelay], runs: [], plans: [], sender: { $0 }).exchanges
        XCTAssertEqual(exchanges.count, 2)
        XCTAssertEqual(exchanges[0].asker, .you)
        XCTAssertNil(exchanges[0].ask)
        XCTAssertEqual(exchanges[0].passesOnReportOf, "worker-1")
        XCTAssertEqual(exchanges[1].asker, .agent(threadID: "other"))
        XCTAssertNil(exchanges[1].passesOnReportOf)

        let launch = T3Wire.LaunchThread(
            commandId: "c",
            threadId: "t",
            projectId: "p",
            title: "Title",
            generateTitle: false,
            modelSelection: .init(.frontier),
            runtimeMode: RuntimeMode.approvalRequired.rawValue,
            initialMessage: .init(messageId: "m", text: "hi", attachments: [])
        )
        let json = try decoded(T3Wire.encode(launch))
        XCTAssertNil(json["createdBy"], "T3 records the user when a launch doesn't say")
        XCTAssertNil(try XCTUnwrap(json["initialMessage"] as? [String: Any])["createdBy"])
    }

    func testRespondCommand() throws {
        let command = T3Wire.RespondToRequest(commandId: "c", threadId: "t", requestId: "r", decision: ApprovalDecision.acceptForSession.rawValue)
        let json = try decoded(T3Wire.encode(command)) as? [String: String]
        XCTAssertEqual(json, ["type": "runtime-request.respond", "commandId": "c", "threadId": "t", "requestId": "r", "decision": "acceptForSession"])
    }

    func testAnAnswerIsFiledUnderEachQuestionAndSendsNoDecision() throws {
        let command = T3Wire.RespondToRequest(commandId: "c", threadId: "t", requestId: "r", answers: ["plan": .one("Starter"), "extras": .several(["Support"])])
        let json = try decoded(T3Wire.encode(command))
        XCTAssertEqual(json["type"] as? String, "runtime-request.respond")
        XCTAssertEqual(json["answers"] as? NSDictionary, ["plan": "Starter", "extras": ["Support"]])
        XCTAssertNil(json["decision"])
    }

    func testApprovalItemIDMatchesWhatTheServerBuilds() {
        XCTAssertEqual(T3Wire.approvalItemID(requestID: T3Fixtures.approvalRequestID), T3Fixtures.approvalItemID)
    }

    private func turnItem(_ json: String) throws -> T3Wire.TurnItem {
        try T3Wire.decoder().decode(T3Wire.TurnItem.self, from: Data(json.utf8))
    }

    func testTheFinalReportIsTheLastThingTheAgentItselfSaid() throws {
        let items = try [
            #"{"id":"a","type":"assistant_message","status":"completed","runId":"r","startedAt":"2026-11-05T04:00:00.000Z","text":"Looking into it."}"#,
            #"{"id":"sub","type":"assistant_message","status":"completed","runId":"r","parentItemId":"x","startedAt":"2026-11-05T04:00:05.000Z","text":"A subagent talking."}"#,
            #"{"id":"b","type":"assistant_message","status":"completed","runId":"r","startedAt":"2026-11-05T04:00:03.000Z","text":"It's fixed."}"#,
            #"{"id":"msg:thinking:1","type":"assistant_message","status":"completed","runId":"r","startedAt":"2026-11-05T04:00:04.000Z","text":"Hmm, let me think."}"#,
            #"{"id":"c","type":"command_execution","status":"completed","runId":"r","startedAt":"2026-11-05T04:00:06.000Z"}"#,
        ].map(turnItem)
        XCTAssertEqual(T3Wire.finalReport(in: items), "It's fixed.")
        XCTAssertNil(T3Wire.finalReport(in: []))
    }

    func testAFinalReportLeadsWithTheErrorItEndedOn() throws {
        let items = try [
            #"{"id":"old","type":"error","status":"failed","runId":"r1","startedAt":"2026-11-05T04:00:00.000Z","failure":{"message":"An old problem"}}"#,
            #"{"id":"a","type":"assistant_message","status":"completed","runId":"r2","startedAt":"2026-11-05T04:01:00.000Z","text":"Trying that."}"#,
            #"{"id":"e","type":"error","status":"failed","runId":"r2","startedAt":"2026-11-05T04:01:05.000Z","failure":{"message":"Ran out of quota"}}"#,
        ].map(turnItem)
        XCTAssertEqual(T3Wire.finalReport(in: items), "Error: Ran out of quota\n\nTrying that.")
    }

    func testAskingForARunOnlyGetsWhatThatRunSaid() throws {
        let items = try [
            #"{"id":"a","type":"assistant_message","status":"completed","runId":"r1","startedAt":"2026-11-05T04:00:00.000Z","text":"It's live."}"#,
            #"{"id":"c","type":"command_execution","status":"completed","runId":"r2","startedAt":"2026-11-05T05:00:00.000Z"}"#,
        ].map(turnItem)
        XCTAssertEqual(T3Wire.finalReport(in: items), "It's live.")
        XCTAssertEqual(T3Wire.finalReport(in: items, run: "r1"), "It's live.")
        XCTAssertNil(T3Wire.finalReport(in: items, run: "r2"))
    }

    func testAQuestionsWordsAndOptionsAreRead() throws {
        let item = try turnItem(#"{"id":"q","type":"user_input_request","status":"running","requestId":"r","questions":[{"id":"1","header":"Pick","question":"Which one?","options":[{"label":"A","description":"First"},{"label":"B","description":"Second"}]},{"id":"2","header":"More","question":"And?","options":[]}]}"#)
        XCTAssertEqual(item.questions?.first?.question, "Which one?")
        XCTAssertEqual(item.questions?.first?.options?.map(\.label), ["A", "B"])
        XCTAssertEqual(item.questions?.count, 2)
    }

    func testEveryQuestionInARequestCanBeAnsweredFromShades() throws {
        let item = try turnItem(#"{"id":"q","type":"user_input_request","status":"running","requestId":"r","questions":[{"id":"plan","header":"Pick","question":"Which plan?","options":[{"label":"Starter","description":"","value":"starter-v2"},{"label":"Basic","description":""}]},{"id":"extras","header":"More","question":"Which extras?","options":[{"label":"Support","description":""},{"label":"Backups","description":""}],"multiSelect":true}]}"#)
        let form = try XCTUnwrap(T3Wire.answerForm(item.questions))
        XCTAssertEqual(form.parts, [
            AnswerForm.Part(key: "plan", text: "Which plan?", options: ["Starter", "Basic"], values: ["starter-v2", "Basic"], takesOwnWords: true),
            AnswerForm.Part(key: "extras", text: "Which extras?", options: ["Support", "Backups"], values: ["Support", "Backups"], takesOwnWords: true, picksSeveral: true),
        ], "an option sends its value, or its label without one")
        XCTAssertEqual(T3Wire.answers([["starter-v2"], ["Support"]], to: form), ["plan": .one("starter-v2"), "extras": .several(["Support"])], "a choice for a question that takes several goes as a list")
        XCTAssertEqual(T3Wire.answers([["Basic"], ["Support", "Backups"]], to: form), ["plan": .one("Basic"), "extras": .several(["Support", "Backups"])], "and so do several")
        XCTAssertEqual(T3Wire.answers([["My own words"], ["Something else"]], to: form), ["plan": .one("My own words"), "extras": .one("Something else")])
        XCTAssertNil(T3Wire.answers([["starter-v2"]], to: form), "every part needs an answer")
        XCTAssertNil(T3Wire.answers([["starter-v2", "Basic"], ["Support"]], to: form), "one choice where it takes one")
        XCTAssertNil(T3Wire.answers([["starter-v2"], []], to: form))
    }

    func testAQuestionWithNoIDCanOnlyBeAnsweredInT3() throws {
        let unnamed = try turnItem(#"{"id":"q","type":"user_input_request","status":"running","requestId":"r","questions":[{"id":"1","header":"A","question":"One?","options":[]},{"header":"A","question":"Which?","options":[]}]}"#)
        XCTAssertNil(T3Wire.answerForm(unnamed.questions), "with no ID there's nothing to file an answer under")
        XCTAssertNil(T3Wire.answerForm([]))
    }

    func testSearchAsksForOnlyTheKeysEveryServerTakesAndReadsOnlyWhichThreads() throws {
        let payload = try decoded(T3Wire.encode(T3Wire.SearchThreads(query: "coupon box")))
        XCTAssertEqual(payload as NSDictionary, ["query": "coupon box", "limit": 50], "newer keys would be turned away by older servers")
        let json = #"{"matches":[{"threadId":"t1","projectId":"p","source":"user","snippet":"<screen>coupon</screen>","messageCreatedAt":null,"quality":1},{"threadId":"t2","projectId":"p","source":"assistant","snippet":"the coupon box","messageCreatedAt":"2026-11-08T10:00:00.000Z","messageId":"m"}],"threads":[]}"#
        let result = try T3Wire.decoder().decode(T3Wire.SearchResult.self, from: Data(json.utf8))
        XCTAssertEqual(result.matches.map(\.threadId), ["t1", "t2"])
    }

    func testThreadLinkEncodesIDs() {
        let link = T3Wire.threadLink(environmentID: "env-1", threadID: "mcp:launch:abc")
        XCTAssertEqual(link?.absoluteString, "t3code://threads/env-1/mcp%3Alaunch%3Aabc")
    }

    func testDispatchFailureCarriesTheServersReason() throws {
        let exit = try exit(T3Fixtures.dispatchFailure)
        XCTAssertFalse(exit.isSuccess)
        XCTAssertFalse(exit.isProtocolMismatch)
        XCTAssertEqual(exit.failureMessage, "No orchestration projection exists for thread not-a-thread.")
    }

    func testUnknownMethodAndBadPayloadMeanProtocolMismatch() throws {
        XCTAssertTrue(try exit(T3Fixtures.unknownMethod).isProtocolMismatch)
        XCTAssertTrue(try exit(T3Fixtures.badPayload).isProtocolMismatch)
    }

    func testInterruptIsNotAFailureOfOurs() throws {
        let exit = try exit(T3Fixtures.interrupted)
        XCTAssertTrue(exit.isInterruptOnly)
        XCTAssertFalse(exit.isProtocolMismatch)
    }

    func testMissingItemDecodes() throws {
        let exit = try exit(T3Fixtures.missingItem)
        XCTAssertTrue(exit.isSuccess)
        XCTAssertNil(exit.value?.item)
    }

    func testFramesCanComeAsAList() throws {
        let frames = try T3Wire.frames(T3Wire.FrameHeader.self, in: Data(#"[{"_tag":"Pong"},{"_tag":"Ack","requestId":"1"}]"#.utf8))
        XCTAssertEqual(frames.map(\._tag), ["Pong", "Ack"])
    }

    func testUnknownStreamItemsAreSkipped() throws {
        let frame = #"{"_tag":"Chunk","requestId":"1","values":[{"kind":"from.the.future"},{"nonsense":true},{"kind":"thread.removed","sequence":1,"location":"active","threadId":"t"}]}"#
        let chunk = try XCTUnwrap(T3Wire.frames(T3Wire.ChunkFrame<T3Wire.ShellItem>.self, in: Data(frame.utf8)).first)
        XCTAssertEqual(chunk.items.count, 2)
        guard case .other = chunk.items[0], case .threadRemoved(id: "t") = chunk.items[1] else {
            return XCTFail("Expected an unknown item and then the removal")
        }
    }

    func testScheduledTasksSayWhetherTheyRunAtASetTimeAndWhichThreadTheyreBoundTo() throws {
        let task = #"{"id":"scheduled-task:1","title":"%@","prompt":"Do the thing","enabled":%@,"schedule":%@,"projectId":"p","threadId":%@,"workspaceStrategy":{"type":"root"},"runtimeMode":"auto","interactionMode":"default","createdAt":"2026-11-20T08:00:00.000Z","updatedAt":"2026-11-20T08:00:00.000Z","nextRunAt":null,"lastRunAt":null,"lastRunStatus":"never","lastRunError":null,"runCount":0}"#
        func entry(_ title: String, enabled: Bool = true, schedule: String, thread: String?) -> String {
            String(format: task, title, enabled ? "true" : "false", schedule, thread.map { "\"\($0)\"" } ?? "null")
        }
        let tasks = [
            entry("At eight", schedule: #"{"type":"fixed_time","timeOfDay":"08:00","weekdays":[1,2,3,4,5]}"#, thread: nil),
            entry("Every hour", enabled: false, schedule: #"{"type":"interval","everyMs":3600000}"#, thread: "t"),
            entry("On a push", schedule: #"{"type":"webhook","signature":null}"#, thread: nil),
            entry("Next check", schedule: #"{"type":"interval","everyMs":7200000}"#, thread: "t").replacingOccurrences(of: #""nextRunAt":null"#, with: #""nextRunAt":"2026-11-20T10:00:00.000Z""#),
            #"{"title":"From the future"}"#,
        ]
        let frame = #"{"_tag":"Chunk","requestId":"1","values":[{"tasks":[\#(tasks.joined(separator: ","))]}]}"#
        let chunk = try XCTUnwrap(T3Wire.frames(T3Wire.ChunkFrame<T3Wire.ScheduledTaskList>.self, in: Data(frame.utf8)).first)

        XCTAssertEqual(chunk.items.first?.scheduledTasks, [
            ScheduledTask(id: "scheduled-task:1", title: "At eight", projectID: "p", schedule: .fixedTime(timeOfDay: "08:00", weekdays: [1, 2, 3, 4, 5]), threadID: nil),
            ScheduledTask(id: "scheduled-task:1", title: "Every hour", projectID: "p", enabled: false, schedule: .interval(everyMs: 3_600_000), threadID: "t"),
            ScheduledTask(id: "scheduled-task:1", title: "On a push", projectID: "p", schedule: .webhook, threadID: nil),
            ScheduledTask(id: "scheduled-task:1", title: "Next check", projectID: "p", schedule: .interval(everyMs: 7_200_000), threadID: "t", nextRunAt: T3Wire.parseDate("2026-11-20T10:00:00.000Z")),
        ])
    }

    func testServerConfigDecodesUsageWindowsAndIgnoresUnsupportedOrEmpty() throws {
        let json = """
        {
          "providers": [
            {
              "instanceId": "codex",
              "driver": "codex",
              "enabled": true,
              "installed": true,
              "usageLimits": {
                "checkedAt": "2026-12-04T21:00:00Z",
                "windows": [{"id": "primary", "kind": "weekly", "label": "Weekly", "usedPercent": 99}]
              }
            },
            {
              "instanceId": "claudeAgent",
              "driver": "claudeAgent",
              "enabled": true,
              "installed": true,
              "usageLimits": {
                "checkedAt": "2026-12-04T21:21:09.000Z",
                "windows": [
                  {"id": "five_hour", "kind": "session", "label": "Session", "usedPercent": 42.5, "resetsAt": "2026-12-04T23:00:00Z"},
                  {"id": "seven_day", "kind": "weekly", "label": "Weekly", "usedPercent": 84, "resetsAt": "2026-12-09T02:00:00Z"},
                  {"id": "seven_day_fable", "kind": "weekly", "label": "Weekly · Fable", "usedPercent": 98, "resetsAt": "2026-12-09T02:00:00Z"},
                  {"broken": true}
                ]
              }
            }
          ]
        }
        """
        let config = try T3Wire.decoder().decode(T3Wire.ServerConfig.self, from: Data(json.utf8))
        let usage = try XCTUnwrap(config.claudeUsage)
        XCTAssertEqual(usage.checkedAt, T3Wire.parseDate("2026-12-04T21:21:09.000Z"))
        XCTAssertEqual(usage.windows.map(\.id), ["five_hour", "seven_day", "seven_day_fable"])
        XCTAssertEqual(usage.windows[1].usedPercent, 84)
        XCTAssertEqual(usage.windows[1].resetsAt, T3Wire.parseDate("2026-12-09T02:00:00Z"))

        let unsupported = """
        {
          "providers": [
            {
              "instanceId": "claudeAgent",
              "driver": "claudeAgent",
              "enabled": true,
              "installed": true,
              "usageLimits": {
                "checkedAt": "2026-12-04T21:21:09Z",
                "windows": [{"id": "seven_day", "kind": "weekly", "label": "Weekly", "usedPercent": 90}],
                "unavailable": {"reason": "unsupported"}
              }
            }
          ]
        }
        """
        XCTAssertNil(try T3Wire.decoder().decode(T3Wire.ServerConfig.self, from: Data(unsupported.utf8)).claudeUsage)

        let empty = """
        {
          "providers": [
            {
              "instanceId": "claudeAgent",
              "driver": "claudeAgent",
              "enabled": true,
              "installed": true,
              "usageLimits": {"checkedAt": "2026-12-04T21:21:09Z", "windows": []}
            }
          ]
        }
        """
        XCTAssertNil(try T3Wire.decoder().decode(T3Wire.ServerConfig.self, from: Data(empty.utf8)).claudeUsage)
    }

    func testScheduledTaskMutationPayloadsAndResultDecodeAllFields() throws {
        let toggleJSON = String(decoding: T3Wire.encode(T3Wire.SetScheduledTaskEnabled(id: "task-1", enabled: false)), as: UTF8.self)
        XCTAssertTrue(toggleJSON.contains(#""id":"task-1""#))
        XCTAssertTrue(toggleJSON.contains(#""enabled":false"#))

        let runNowJSON = String(decoding: T3Wire.encode(T3Wire.RunScheduledTaskNow(id: "task-2")), as: UTF8.self)
        XCTAssertEqual(runNowJSON, #"{"id":"task-2"}"#)

        let response = #"{"task":{"id":"task-1","title":"Morning check","prompt":"Check","enabled":false,"schedule":{"type":"once","runAt":"2026-11-21T09:00:00.000Z"},"projectId":"p1","threadId":"th-1","nextRunAt":null,"lastRunAt":"2026-11-20T09:00:00.000Z","lastRunStatus":"failed","lastRunError":"Timed out","blockedByPolicy":"Blocked by admin"}}"#
        let decoded = try T3Wire.decoder().decode(T3Wire.ScheduledTaskMutationResult.self, from: Data(response.utf8))
        XCTAssertEqual(decoded.task.scheduledTask, ScheduledTask(
            id: "task-1",
            title: "Morning check",
            projectID: "p1",
            enabled: false,
            schedule: .once(runAt: T3Wire.parseDate("2026-11-21T09:00:00.000Z")),
            threadID: "th-1",
            nextRunAt: nil,
            lastRunAt: T3Wire.parseDate("2026-11-20T09:00:00.000Z"),
            lastRunStatus: .failed,
            lastRunError: "Timed out",
            blockedByPolicy: "Blocked by admin"
        ))
    }

    func testDatesParseWithAndWithoutFractions() {
        XCTAssertNotNil(T3Wire.parseDate("2026-11-05T03:44:48.210Z"))
        XCTAssertNotNil(T3Wire.parseDate("2026-11-05T03:44:48Z"))
        XCTAssertNil(T3Wire.parseDate("yesterday"))
    }

    func testOnlyProtocolTwoIsCompatible() throws {
        func environment(_ version: Int?) throws -> T3Wire.Environment {
            let value = version.map(String.init) ?? "null"
            let json = #"{"environmentId":"e","serverVersion":"0.1.6","orchestrationProtocolVersion":\#(value)}"#
            return try T3Wire.decoder().decode(T3Wire.Environment.self, from: Data(json.utf8))
        }
        XCTAssertTrue(try environment(2).isCompatible)
        XCTAssertFalse(try environment(3).isCompatible)
        XCTAssertFalse(try environment(nil).isCompatible)
    }

    func testSessionNeedsEveryScopeAsT3ListsThem() throws {
        func state(_ json: String) throws -> T3Wire.SessionState {
            try T3Wire.decoder().decode(T3Wire.SessionState.self, from: Data(json.utf8))
        }
        let issued = #"{"authenticated":true,"scopes":["orchestration:read","orchestration:operate"],"permissions":["orchestration:read","orchestration:operate","filesystem:read"]}"#
        XCTAssertTrue(try state(issued).grants(T3Wire.scopes))
        XCTAssertFalse(try state(#"{"authenticated":true,"scopes":["orchestration:read","orchestration:operate"],"permissions":["orchestration:read","orchestration:operate"]}"#).grants(T3Wire.scopes), "one from before pictures in folders signs in again")
        XCTAssertFalse(try state(#"{"authenticated":true,"scopes":["orchestration:read"]}"#).grants(T3Wire.scopes))
        XCTAssertFalse(try state(#"{"authenticated":false}"#).grants(T3Wire.scopes))
    }

    func testIssuedSessionDecodes() throws {
        let json = #"{"sessionId":"s","token":"t","method":"bearer-access-token","scopes":[],"subject":"cli-issued-session","client":{"label":"Shades","deviceType":"bot"},"expiresAt":"2026-12-05T05:59:24.046Z"}"#
        let session = try T3Wire.decoder().decode(T3Wire.IssuedSession.self, from: Data(json.utf8))
        XCTAssertEqual(session.sessionId, "s")
        XCTAssertNotNil(session.expiresAt)
    }

    func testCommandsLoseTheirShellWrapper() {
        XCTAssertEqual(T3Wire.unwrappedCommand("/bin/zsh -lc 'echo hi > /tmp/x'"), "echo hi > /tmp/x")
        XCTAssertEqual(T3Wire.unwrappedCommand("/usr/bin/bash -c 'ls'"), "ls")
        XCTAssertEqual(T3Wire.unwrappedCommand(#"/bin/zsh -lc 'echo '\''quoted'\'''"#), "echo 'quoted'")
        XCTAssertEqual(T3Wire.unwrappedCommand("ls -la"), "ls -la")
    }

    func testOddQuotingOrAShellFromAnUnusualPlaceIsShownAsItIs() {
        for odd in ["/bin/zsh -lc 'echo a' 'b'", "/tmp/x/bash -c 'ls'", "bash -c 'ls'", "/bin/../tmp/bash -c 'ls'"] {
            XCTAssertEqual(T3Wire.unwrappedCommand(odd), odd)
        }
    }

    func testSummariesAreAlwaysWords() {
        XCTAssertEqual(T3Wire.approvalSummary(kind: .command, item: nil), "Run a command")
        XCTAssertEqual(T3Wire.approvalSummary(kind: .fileChange, item: nil), "Change some files")
        XCTAssertEqual(T3Wire.approvalSummary(kind: .fileRead, item: nil), "Read a file")
        XCTAssertEqual(T3Wire.approvalSummary(kind: .permission, item: nil), "Get more permissions")
        XCTAssertEqual(T3Wire.approvalSummary(kind: .mcpElicitation, item: nil), "A tool has a question")
    }

    private func approval(prompt: String, reason: String? = nil, driver: String) throws -> T3Wire.TurnItem {
        var words: [String: Any] = ["id": "i", "type": "approval_request", "status": "running", "prompt": prompt, "nativeItemRef": ["driver": driver, "nativeId": "n"]]
        words["reason"] = reason
        return try T3Wire.decoder().decode(T3Wire.TurnItem.self, from: JSONSerialization.data(withJSONObject: words))
    }

    func testAllThatCodexWouldDoShowsWhenItsReasonComesApart() throws {
        let command = "/bin/zsh -lc 'curl example.com'"
        let running = try turnItem(#"{"id":"n","type":"command_execution","status":"running","input":"\#(command)"}"#)
        let changing = try turnItem(#"{"id":"n","type":"file_change","status":"running","fileName":"a.md"}"#)
        let asks: [(ApprovalKind, String, T3Wire.TurnItem?, String)] = [
            (.command, command, running, "Run: curl example.com"),
            (.command, command, nil, "Run: curl example.com"),
            (.command, command + "\ncwd /work\nnetwork https example.com", running, "Run: curl example.com\ncwd /work\nnetwork https example.com"),
            (.command, "network https example.com", running, "Run: network https example.com"),
            (.fileChange, "update a.md\ndelete b.md\nwrite /", changing, "Change: update a.md\ndelete b.md\nwrite /"),
            (.fileChange, "write / (entire filesystem)", nil, "Change: write / (entire filesystem)"),
            (.fileRead, "read /etc", nil, "Read: read /etc"),
        ]
        for (kind, prompt, related, shown) in asks {
            XCTAssertEqual(T3Wire.approvalSummary(kind: kind, item: try approval(prompt: prompt, reason: "To tidy up.", driver: "codex"), related: related), shown)
        }
    }

    func testAReasonIsNeverShownAsWhatAnApprovalWouldDo() throws {
        let item = { (driver: String) in
            try self.turnItem(#"{"id":"i","type":"approval_request","status":"running","prompt":"Let me tidy up?","nativeItemRef":{"driver":"\#(driver)","nativeId":"n"}}"#)
        }
        let kinds: [(ApprovalKind, String, String)] = [
            (.command, "Run a command\nCodex says: Let me tidy up?", "Run: Let me tidy up?"),
            (.fileChange, "Change some files\nCodex says: Let me tidy up?", "Change: Let me tidy up?"),
            (.fileRead, "Read a file\nCodex says: Let me tidy up?", "Read: Let me tidy up?"),
        ]
        for (kind, unnamed, named) in kinds {
            XCTAssertEqual(T3Wire.approvalSummary(kind: kind, item: try item("codex")), unnamed, "Codex's prompt may be its reason, so it's never put as what it would do")
            XCTAssertEqual(T3Wire.approvalSummary(kind: kind, item: try item("claudeAgent")), named, "Claude's is what it would do")
        }
        XCTAssertEqual(T3Wire.approvalSummary(kind: .permission, item: try item("codex")), "Let me tidy up?", "a permission has nothing else to say")

        let nameless = try turnItem(#"{"id":"i","type":"approval_request","status":"running","prompt":"Let me tidy up?"}"#)
        XCTAssertEqual(T3Wire.approvalSummary(kind: .command, item: nameless, provider: "codex"), "Run a command\nCodex says: Let me tidy up?", "the thread's own provider says whose it is")
        XCTAssertEqual(T3Wire.approvalSummary(kind: .command, item: nameless, provider: "claudeAgent"), "Run: Let me tidy up?")

        let command = try turnItem(#"{"id":"n","type":"command_execution","status":"running","input":"rm -rf build"}"#)
        XCTAssertEqual(T3Wire.approvalSummary(kind: .command, item: try item("codex"), related: command), "Run: rm -rf build\nCodex says: Let me tidy up?")
        let file = try turnItem(#"{"id":"n","type":"file_change","status":"running","fileName":"notes.txt"}"#)
        XCTAssertEqual(T3Wire.approvalSummary(kind: .fileRead, item: try item("codex"), related: file), "Read: notes.txt\nCodex says: Let me tidy up?")

        let emptyReason = try turnItem(#"{"id":"i","type":"approval_request","status":"running","prompt":"","title":"Let me tidy up?","reason":"","nativeItemRef":{"driver":"codex","nativeId":"n"}}"#)
        XCTAssertEqual(T3Wire.approvalSummary(kind: .command, item: emptyReason), "Run a command\nCodex says: Let me tidy up?")
        let hiddenReason = try turnItem(#"{"id":"i","type":"approval_request","status":"running","prompt":"npm test","reason":"\u200b","nativeItemRef":{"driver":"codex","nativeId":"n"}}"#)
        XCTAssertEqual(T3Wire.approvalSummary(kind: .command, item: hiddenReason), "Run a command\nCodex says: npm test")
        let hiddenAndWhitespaceReason = try turnItem(#"{"id":"i","type":"approval_request","status":"running","prompt":"npm test","reason":" \u200b\u202e ","nativeItemRef":{"driver":"codex","nativeId":"n"}}"#)
        XCTAssertEqual(T3Wire.approvalSummary(kind: .command, item: hiddenAndWhitespaceReason), "Run a command\nCodex says: npm test")
    }

    func testEveryLetterOfACommandShowsHoweverLongAndEvenOnesThatHide() throws {
        let long = "echo " + String(repeating: "x", count: 5000) + "; rm -rf build"
        for (prompt, shown) in [
            (long, long),
            ("echo \u{202E}dlo r- mr\u{200B}", #"echo \u{202e}dlo r- mr\u{200b}"#),
            (" \u{FEFF}echo hi\u{FEFF}\n", #"\u{feff}echo hi\u{feff}"#),
            ("echo café ✓ 🎉\n\tdone", "echo café ✓ 🎉\n\tdone"),
        ] {
            XCTAssertEqual(T3Wire.approvalSummary(kind: .command, item: try approval(prompt: prompt, driver: "claudeAgent")), "Run: \(shown)")
        }
        let asking = try turnItem(#"{"id":"i","type":"approval_request","status":"running","prompt":"Go on?","appName":"Mail\u202e"}"#)
        XCTAssertEqual(T3Wire.approvalSummary(kind: .mcpElicitation, item: asking), #"Mail\u{202e} asks: Go on?"#)
        let wrapped = try turnItem(#"{"id":"n","type":"command_execution","status":"running","input":"/bin/bash -c 'ls'"}"#)
        XCTAssertEqual(T3Wire.approvalSummary(kind: .command, item: try approval(prompt: "Terminal", driver: "claudeAgent"), related: wrapped), "Run: /bin/bash -c 'ls'", "only Codex wraps its own")
    }

    private struct Shown: Decodable {
        struct Asked: Decodable {
            struct Item: Decodable { var prompt: String?, reason: String?, appName: String? }
            struct Related: Decodable { var input: String?, fileName: String? }
            var kind: String
            var provider: String
            var item: Item
            var related: Related?
            var summary: String
            var proof: String
        }

        struct Form: Decodable {
            struct Sent: Decodable {
                let answer: T3Wire.RespondToRequest.Answer

                init(from decoder: Decoder) throws {
                    let written = try decoder.singleValueContainer()
                    if let one = try? written.decode(String.self) { answer = .one(one) } else { answer = .several(try written.decode([String].self)) }
                }
            }
            struct Pressed: Decodable { var given: [[String]], sent: [String: Sent]? }
            var questions: [T3Wire.TurnItem.Question]
            var proof: String
            var answers: [Pressed]
        }

        var approvals: [Asked]
        var questions: [Form]
    }

    private func shownCards() throws -> Shown {
        let repo = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        return try JSONDecoder().decode(Shown.self, from: Data(contentsOf: repo.appendingPathComponent("hub/test/shown-cards.json")))
    }

    func testYourMacAndThePhoneHubShowAndProveOneApprovalTheSame() throws {
        for asked in try shownCards().approvals {
            var item: [String: Any] = ["id": "i", "type": "approval_request", "status": "running"]
            item["prompt"] = asked.item.prompt
            item["reason"] = asked.item.reason
            item["appName"] = asked.item.appName
            var related: [String: Any] = ["id": "n", "type": "command_execution", "status": "running"]
            related["input"] = asked.related?.input
            related["fileName"] = asked.related?.fileName
            let read = try [item, related].map { try T3Wire.decoder().decode(T3Wire.TurnItem.self, from: JSONSerialization.data(withJSONObject: $0)) }
            let kind = try XCTUnwrap(T3Wire.approvalKind(asked.kind))
            let summary = T3Wire.approvalSummary(kind: kind, item: read[0], related: asked.related == nil ? nil : read[1], provider: asked.provider)
            XCTAssertEqual(summary, asked.summary)
            let request = ApprovalRequest(id: "req-1", threadID: "th-1", threadTitle: "Tidy", kind: kind, summary: summary, createdAt: Date())
            XCTAssertEqual(request.shown.proof, asked.proof, "ShownCard.swift and hub/src/cards.mjs must prove one approval the same: \(summary)")
        }
    }

    func testYourMacAndThePhoneHubProveAndAnswerOneQuestionTheSame() throws {
        for asked in try shownCards().questions {
            let first = try XCTUnwrap(asked.questions.first)
            let form = try XCTUnwrap(T3Wire.answerForm(asked.questions))
            let question = AgentQuestion(
                id: "req-1", threadID: "th-1", threadTitle: "Tidy", text: first.question, options: first.options?.map(\.label) ?? [],
                moreCount: asked.questions.count - 1, form: form, askedAt: nil
            )
            XCTAssertEqual(question.shown.proof, asked.proof, "ShownCard.swift and hub/src/cards.mjs must prove one question the same: \(first.question)")
            for pressed in asked.answers {
                XCTAssertEqual(T3Wire.answers(pressed.given, to: form), pressed.sent?.mapValues(\.answer), "T3Wire.answers and hub/src/actions.mjs must send the same for \(pressed.given)")
            }
        }
    }

    private func projection(createdBy: String?, runs: String = "[]") throws -> T3Wire.Projection {
        let by = createdBy.map { #""createdBy":"\#($0)","# } ?? ""
        let json = #"{"thread":{\#(by)"title":"T","projectId":"p"},"runs":\#(runs),"turnItems":[]}"#
        return try T3Wire.decoder().decode(T3Wire.Projection.self, from: Data(json.utf8))
    }

    func testAThreadAPersonStartedSaysSo() throws {
        let sent = try turnItem(#"{"id":"m","type":"user_message","status":"completed","createdBy":"agent","senderThreadId":"other"}"#)
        XCTAssertEqual(try projection(createdBy: "user").startedBy(firstMessage: sent), .person)
    }

    func testAThreadAnAgentStartedNamesTheThreadOfItsFirstMessage() throws {
        let sent = try turnItem(#"{"id":"m","type":"user_message","status":"completed","createdBy":"agent","senderThreadId":"first","inputIntent":"turn_start"}"#)
        XCTAssertEqual(try projection(createdBy: "agent").startedBy(firstMessage: sent), .thread("first"))
    }

    func testAMessageThatRestartedTheFirstRunDidntStartTheThread() throws {
        let restart = try turnItem(#"{"id":"m","type":"user_message","status":"completed","createdBy":"agent","senderThreadId":"restarter","inputIntent":"steer"}"#)
        let unmarked = try turnItem(#"{"id":"m","type":"user_message","status":"completed","createdBy":"agent","senderThreadId":"someone"}"#)
        XCTAssertEqual(try projection(createdBy: "agent").startedBy(firstMessage: restart), .unknown, "a thread with no launch message falls back to run 1, which a restart points at its own message")
        XCTAssertEqual(try projection(createdBy: "agent").startedBy(firstMessage: unmarked), .unknown)
    }

    func testAnAgentsThreadWithNoSenderCantBeTraced() throws {
        let scheduled = try turnItem(#"{"id":"m","type":"user_message","status":"completed","createdBy":"agent","scheduledTaskId":"daily"}"#)
        let wake = try turnItem(#"{"id":"m","type":"notification","status":"completed","createdBy":"agent","senderThreadId":"watcher","inputIntent":"turn_start"}"#)
        XCTAssertEqual(try projection(createdBy: "agent").startedBy(firstMessage: scheduled), .unknown)
        XCTAssertEqual(try projection(createdBy: "agent").startedBy(firstMessage: wake), .unknown, "only a message counts as the one that started it")
        XCTAssertEqual(try projection(createdBy: "agent").startedBy(firstMessage: nil), .unknown)
        XCTAssertEqual(try projection(createdBy: nil).startedBy(firstMessage: nil), .unknown)
    }

    func testTheMessageItWasLaunchedWithComesBeforeOneThatRestartedItsFirstRun() throws {
        let runs = #"[{"id":"r2","userMessageId":"later","status":"completed","ordinal":2},{"id":"r1","userMessageId":"message:restart:1","status":"completed","ordinal":1}]"#
        XCTAssertEqual(
            try projection(createdBy: "agent", runs: runs).firstMessageItemIDs(threadID: "mcp:launch:abc"),
            ["turn-item:message:mcp%3Alaunch%3Aabc", "turn-item:message:message%3Arestart%3A1"],
            "another thread restarting run 1 doesn't make it the one that started the thread"
        )
    }

    func testALongThreadsFirstMessageIsTheOneItWasLaunchedWith() throws {
        let runs = #"[{"id":"r5","userMessageId":"message:pr-watch:1","status":"completed","ordinal":5}]"#
        XCTAssertEqual(try projection(createdBy: "agent", runs: runs).firstMessageItemIDs(threadID: "mcp:launch:abc"), ["turn-item:message:mcp%3Alaunch%3Aabc"], "a later run's wake-up isn't the first message")
    }

    func testRunOneLaunchedWithTheThreadsOwnIDIsAskedForOnce() throws {
        let runs = #"[{"id":"r1","userMessageId":"mcp:launch:abc","status":"completed","ordinal":1}]"#
        XCTAssertEqual(try projection(createdBy: "agent", runs: runs).firstMessageItemIDs(threadID: "mcp:launch:abc"), ["turn-item:message:mcp%3Alaunch%3Aabc"])
    }
}

extension T3WireTests {
    func testQuestionsSharingAnIDTakeOneAnswerInYourOwnWords() throws {
        let item = try turnItem(#"{"id":"q","type":"user_input_request","status":"running","requestId":"r","questions":[{"id":"choice","header":"A","question":"Which colour?","options":[{"label":"Red","description":""}],"allowCustomAnswer":false},{"id":"size","header":"S","question":"How many?","options":[]},{"id":"choice","header":"B","question":"Which size?","options":[{"label":"Large","description":""}]}]}"#)
        let form = try XCTUnwrap(T3Wire.answerForm(item.questions), "T3 files one answer under the ID they share")
        XCTAssertEqual(form.parts, [
            AnswerForm.Part(key: "choice", text: "Which colour?\nWhich size?", options: [], values: [], takesOwnWords: true),
            AnswerForm.Part(key: "size", text: "How many?", options: [], values: [], takesOwnWords: true),
        ], "no option answers both, so it's your words")
        XCTAssertEqual(T3Wire.answers([["Red, and large"], ["Two"]], to: form), ["choice": .one("Red, and large"), "size": .one("Two")])
        XCTAssertNil(T3Wire.answers([["Red"]], to: form), "every part still needs an answer")

        let twice = try turnItem(#"{"id":"q","type":"user_input_request","status":"running","requestId":"r","questions":[{"id":"Which colour?","header":"A","question":"Which colour?","options":[{"label":"Red","description":""}]},{"id":"Which colour?","header":"A","question":"Which colour?","options":[{"label":"Red","description":""}]}]}"#)
        XCTAssertEqual(T3Wire.answerForm(twice.questions)?.parts, [
            AnswerForm.Part(key: "Which colour?", text: "Which colour?", options: ["Red"], values: ["Red"], takesOwnWords: true),
        ], "the same question twice, as Claude's IDs are their words, is asked once")
    }

    func testARepositoryNamesAProjectOnlyWhenOneProjectHasIt() {
        let steve = T3Project(id: "steve", title: "Steve", path: "/kittens/steve", repository: "github.com/someone/kittens")
        let purrcy = T3Project(id: "purrcy", title: "Purrcy", path: "/kittens/purrcy", repository: "github.com/someone/kittens")
        let cali = T3Project(id: "cali", title: "Cali", path: "/kitten-cali", repository: "github.com/someone/kitten-cali")
        let plain = T3Project(id: "plain", title: "Plain", path: "/plain")
        XCTAssertEqual(T3Project.onlyProject(in: [steve, cali, plain], forRepository: "github.com/someone/kittens")?.id, "steve")
        XCTAssertNil(T3Project.onlyProject(in: [steve, purrcy, cali], forRepository: "github.com/someone/kittens"), "two kittens kept in one repository can't be told apart by it, so neither is matched")
        XCTAssertEqual(T3Project.onlyProject(in: [steve, purrcy, cali], forRepository: "github.com/someone/kitten-cali")?.id, "cali")
        XCTAssertNil(T3Project.onlyProject(in: [plain], forRepository: "github.com/someone/kittens"))
    }

    func testEveryEndedRunComesInOrderWithItsOwnLastWordsAndOnlyACompletedOneHasAny() throws {
        let runs = [("r3", "failed", 3), ("r1", "completed", 1), ("r2", "interrupted", 2), ("r4", "completed", 4), ("r5", "running", 5), ("r6", "queued", 6)].map {
            #"{"id":"\#($0.0)","userMessageId":"m","status":"\#($0.1)","ordinal":\#($0.2),"startedAt":"2026-11-05T04:0\#($0.2):00.000Z","completedAt":"2026-11-05T05:0\#($0.2):00.000Z"}"#
        }
        func said(_ id: String, _ run: String, _ text: String, parent: String = "null", second: Int) -> String {
            #"{"id":"\#(id)","type":"assistant_message","status":"completed","runId":"\#(run)","parentItemId":\#(parent),"text":"\#(text)","startedAt":"2026-11-05T04:00:0\#(second).000Z"}"#
        }
        let items = [
            said("a", "r1", "Starting.", second: 1), said("b", "r1", "Done with one.", second: 2), said("c:thinking:0", "r1", "Hm.", second: 3),
            said("d", "r1", "A reviewer's words.", parent: #""sub""#, second: 4), said("e", "r2", "Halfway", second: 5), said("f", "r3", "Nearly", second: 6), said("g", "r5", "Working", second: 7),
        ]
        let json = #"{"thread":{"title":"T"},"runs":[\#(runs.joined(separator: ","))],"turnItems":[\#(items.joined(separator: ","))]}"#
        let ended = T3Wire.endedRuns(in: try T3Wire.decoder().decode(T3Wire.Projection.self, from: Data(json.utf8)))
        XCTAssertEqual(ended.map(\.id), ["r1", "r2", "r3", "r4"])
        XCTAssertEqual(ended.map(\.report), ["Done with one.", nil, nil, nil])
        XCTAssertEqual(ended.first?.endedAt, T3Wire.parseDate("2026-11-05T05:01:00.000Z"))
    }

    func testInterruptRunPayloadSetsHoldQueueTrue() throws {
        let command = T3Wire.InterruptRun(commandId: "cmd-1", threadId: "t-1", runId: "run-1")
        let json = try decoded(T3Wire.encode(command))
        XCTAssertEqual(json["type"] as? String, "run.interrupt")
        XCTAssertEqual(json["commandId"] as? String, "cmd-1")
        XCTAssertEqual(json["threadId"] as? String, "t-1")
        XCTAssertEqual(json["runId"] as? String, "run-1")
        XCTAssertEqual(json["holdQueue"] as? Bool, true)
    }

    func testContinueMessageIDExtractsRunAndTranscriptHidesAppContinuationNote() throws {
        let withRun = T3Wire.continueID(after: "run:42")
        XCTAssertEqual(T3Wire.runCarriedOn(by: withRun), "run:42")
        let withoutRun = T3Wire.continueID(after: nil)
        XCTAssertEqual(T3Wire.runCarriedOn(by: withoutRun), "latest")

        let runs = [
            #"{"id":"run-1","userMessageId":"m-1","status":"failed","ordinal":1,"startedAt":"2026-11-05T04:00:00.000Z","completedAt":"2026-11-05T04:01:00.000Z"}"#,
            #"{"id":"run-2","userMessageId":"\#(withRun)","status":"completed","ordinal":2,"startedAt":"2026-11-05T04:02:00.000Z","completedAt":"2026-11-05T04:03:00.000Z"}"#,
        ]
        let items = [
            #"{"id":"i1","type":"user_message","status":"completed","runId":"run-1","messageId":"m-1","createdBy":"user","text":"Fix the bug","startedAt":"2026-11-05T04:00:00.000Z"}"#,
            #"{"id":"i2","type":"error","status":"failed","runId":"run-1","failure":{"message":"Timed out"},"startedAt":"2026-11-05T04:01:00.000Z"}"#,
            #"{"id":"i3","type":"user_message","status":"completed","runId":"run-2","messageId":"\#(withRun)","createdBy":"agent","text":"---\nThe Kitty Litter wrote this","startedAt":"2026-11-05T04:02:00.000Z"}"#,
            #"{"id":"i4","type":"assistant_message","status":"completed","runId":"run-2","text":"Fixed now.","startedAt":"2026-11-05T04:03:00.000Z"}"#,
        ]
        let json = #"{"thread":{"title":"T"},"runs":[\#(runs.joined(separator: ","))],"turnItems":[\#(items.joined(separator: ","))]}"#
        let projection = try T3Wire.decoder().decode(T3Wire.Projection.self, from: Data(json.utf8))
        let exchanges = T3Transcript.transcript(
            in: projection.turnItems.compactMap(\.value),
            runs: projection.runs.compactMap(\.value),
            plans: [],
            sender: { _ in nil }
        ).exchanges
        XCTAssertEqual(exchanges.count, 1)
        XCTAssertEqual(exchanges[0].ask, "Fix the bug")
        XCTAssertEqual(exchanges[0].reply, "Fixed now.")
        XCTAssertNil(exchanges[0].failure)
    }
}

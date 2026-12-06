import Foundation
import ShadesCore
import ShadesVoice

extension AppController {
    func channelsChanged(_ book: ChannelBook) {
        if stage.isChannelsOpen { stage.updateChannels(book) }
        phone?.publish(book)
    }

    func showOnPhonePressed(_ id: String) {
        guard let thread = latestThreads.first(where: { $0.id == id }), isCatsWork(thread), !isWithShades(thread) else { return }
        onPhone[id] = onPhone[id] == nil ? now() : nil
        channels.refresh()
    }

    func startPhone() {
        guard phone == nil else { return }
        let link = PhoneLink(
            keys: phoneKeys,
            grace: phoneGrace,
            hold: { [weak self] in
                guard let self else { return nil }
                return self.channels.open(threads: self.latestThreads)
            },
            release: { [weak self] in
                guard let self, !self.stage.isChannelsOpen else { return }
                self.channels.close()
            },
            act: { [weak self] in self?.messagesAction($0) },
            sendPush: sendPush,
            now: now,
            plainWords: plainWords
        )
        link.onPaired = { [weak self] in
            self?.stage.showPairing(nil)
            self?.say(CatWords.phonePaired, fades: true)
        }
        link.onWatching = { [weak self] threads in
            self?.channels.phoneLookingAt(threads)
        }
        link.textSize = settings.textSize
        link.readPriorities = { [weak self] in self?.readPriorities($0) ?? Priorities() }
        link.takesFiles = { [weak self] in self?.takesFiles($0) ?? false }
        link.usageLine = { [weak self] in self?.claudeUsageLine }
        link.fetchWorkspaceFile = { [backend] threadID, path in
            await backend.workspaceFile(threadID: threadID, path: path)
        }
        link.transcribeVoice = { [weak self] data, contentType in
            guard let self, let engine = self.voice as? ParakeetVoiceEngine else { return .unavailable }
            do {
                let transcript = try await engine.transcribe(audioData: data, contentType: contentType)
                return .transcribed(transcript.cleaned)
            } catch VoiceError.notPrepared {
                if self.voiceProblem != nil { self.prepareVoice() }
                return .notReady
            } catch VoiceError.unreadableAudio {
                return .unreadable
            } catch {
                return .failed
            }
        }
        phone = link
        for machine in Machine.allCases {
            Task { [weak self, backend] in
                let environment = await backend.environmentID(for: machine)
                guard let self, self.phone === link, let environment, !environment.isEmpty else { return }
                link.t3[machine] = environment
                self.channels.refresh()
            }
        }
        phoneTask = Task { [weak self] in
            do {
                let port = try await link.start(port: 0)
                guard let self, self.phone === link else { return link.stop() }
                self.phoneListening = port
                if await self.reachPhone(), !link.door.hasPhones { self.pairPhone() }
            } catch {
                guard let self, self.phone === link else { return }
                self.phone = nil
                self.say(CatWords.phoneProblem(error), unasked: true)
                // Outside the repo: tailscale serve --bg outlives the app, so the last run's page may still be up.
                self.onTailscale { [stopServingPhone] in await stopServingPhone() }
            }
        }
    }

    func stopPhone() {
        clearWaitingPhonePushes()
        phoneAddress = nil
        phoneListening = nil
        onTailscale { [stopServingPhone] in await stopServingPhone() }
        phoneKeys.save(PhoneKeys.paired, [])
        phoneKeys.save(PhoneKeys.pushes, [])
        guard let link = phone else { return }
        phone = nil
        link.stop()
        stage.showPairing(nil)
    }

    func pairPhone() {
        guard let link = phone, phoneListening != nil else { return }
        Task {
            if phoneAddress == nil, !(await reachPhone()) { return }
            guard phone === link else { return }
            let pairing = link.door.openPairing(now: now())
            stage.showPairing(PhonePairingCard(address: phoneAddress, code: pairing.shown))
            try? await Task.sleep(nanoseconds: UInt64(max(pairing.until.timeIntervalSince(now()), 0) * 1_000_000_000))
            guard link.door.pairing == pairing else { return }
            link.door.closePairing()
            stage.showPairing(nil)
            say(CatWords.pairingRanOut, unasked: true)
        }
    }

    func pairingClosed() {
        phone?.door.closePairing()
    }

    private func reachPhone() async -> Bool {
        guard let port = phoneListening, let link = phone else { return false }
        let result: Result<String, Error>? = await onTailscale { [weak self, servePhone] in
            guard self?.phone === link else { return nil }
            do {
                return .success(try await servePhone(port))
            } catch {
                return .failure(error)
            }
        }.value
        guard phone === link else { return false }
        switch result {
        case .success(let address)?:
            phoneAddress = address
            return true
        case .failure(let error)?:
            say(CatWords.phoneProblem(error))
            return false
        case nil:
            return false
        }
    }

    @discardableResult
    private func onTailscale<Value>(_ ask: @escaping () async -> Value) -> Task<Value, Never> {
        let previous = phoneTailscale
        let turn = Task { () -> Value in
            await previous?.value
            return await ask()
        }
        phoneTailscale = Task { _ = await turn.value }
        return turn
    }
}

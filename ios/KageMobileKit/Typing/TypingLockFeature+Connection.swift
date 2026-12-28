import ComposableArchitecture
import Foundation
import NIOSSH

extension TypingLockFeature {
  /// Brings the one connection and its attach to what is wanted now.
  func settle(_ state: inout State) -> Effect<Action> {
    guard state.lock == .unlocked else { return .none }
    if let locking = lockIfOverdue(&state) { return locking }
    return .merge(holdBack(&state), move(&state), dial(&state), startWaiting(&state), reattach(&state))
  }

  /// The last look before an action is sent, after Face ID and the connection it waited for.
  private func holdBack(_ state: inout State) -> Effect<Action> {
    guard let action = state.waiting else { return .none }
    if let reason = state.surroundings.objections[action.id] { return answerWaiting(.outdated(reason), &state) }
    guard let target = action.fits, target != state.surroundings.shown else { return .none }
    return answerWaiting(.outdated("This tab runs another session now, so its size wasn't changed."), &state)
  }

  private func move(_ state: inout State) -> Effect<Action> {
    guard let link = state.link, link.mac != state.wantedMac else { return .none }
    return .merge(leaveAttach(&state, photosLost: Self.sessionLeft), leaveLink(&state))
  }

  private func dial(_ state: inout State) -> Effect<Action> {
    guard state.link == nil, state.linkAlive == nil, let pass = state.pass?.signs, let wanted = state.wantedMac,
      let mac = state.surroundings.macs[wanted]
    else { return .none }
    state.linksDialled += 1
    state.linkAlive = state.linksDialled
    state.link = Link(number: state.linksDialled, mac: wanted)
    return keepLink(state.linksDialled, to: mac.endpoint, pass)
  }

  private func startWaiting(_ state: inout State) -> Effect<Action> {
    guard let link = state.link?.open?.link, let action = state.waiting else { return .none }
    state.waiting = nil
    let sending = Sending(action: action)
    state.sending.append(sending)
    return .run { [permit = sending.permit] send in
      let result = await Result { try await Self.carryOut(action, over: link, permit) }
      await send(.actionDone(action.id, result.mapError { $0 as? TypingActionProblem ?? .interrupted }))
    }
    .cancellable(id: CancelID.action(action.id))
  }

  /// The answer is the first refusal, if there is one.
  private static func carryOut(
    _ action: TypingAction, over link: MacLink, _ permit: SendPermit
  ) async throws -> KageSSHOutput {
    if let message = action.message, case .say(let session) = action.request {
      return try await link.say(session, message, permit)
    }
    if let answer = action.answer, case .answer(let session) = action.request {
      return try await link.answer(session, answer, permit)
    }
    var answer = try await link.run(action.request, permit)
    for request in action.further {
      let next = try await link.run(request, permit)
      if answer.exitStatus == 0 { answer = next }
    }
    return answer
  }

  private func reattach(_ state: inout State) -> Effect<Action> {
    let served = state.served
    let target = state.link?.open != nil && served?.mac == state.link?.mac ? served : nil
    guard state.attach?.target != target else { return .none }
    let leaving = leaveAttach(&state, photosLost: Self.sessionLeft)
    guard let target, let link = state.link?.open?.link else { return leaving }
    state.attachesStarted += 1
    state.attach = Attach(number: state.attachesStarted, target: target)
    return .merge(leaving, keepAttach(state.attachesStarted, to: target.session, over: link))
  }

  static let sessionLeft = "its session was left first"

  func leaveLink(_ state: inout State) -> Effect<Action> {
    defer { state.link = nil }
    return state.link.map { .cancel(id: CancelID.link($0.number)) } ?? .none
  }

  func leaveAttach(_ state: inout State, photosLost reason: String) -> Effect<Action> {
    guard let attach = state.attach else { return .none }
    if attach.photosOnTheirWay > 0 { state.photoProblem = Self.lost(attach.photosOnTheirWay, "pasted", reason) }
    attach.photosPermit.withdraw()
    state.attach = nil
    return .merge(.cancel(id: CancelID.photos(attach.number)), .cancel(id: CancelID.attach(attach.number)))
  }

  func take(_ link: MacConnectionFeature.OpenLink, _ state: inout State) -> Effect<Action> {
    guard state.link?.number == link.generation, state.link?.open == nil else { return .none }
    state.link?.open = link
    return settle(&state)
  }

  func linkGone(_ number: Int, _ error: (any Error)?, _ state: inout State) -> Effect<Action> {
    guard state.linkAlive == number else { return .none }
    state.linkAlive = nil
    guard let link = state.link, link.number == number else { return settle(&state) }
    let error = error ?? KageSSHError.closed
    let rest = rest(after: error, on: link.mac, state)
    if link.open == nil, Self.cannotSign(error) { return signatureRefused(because: rest.reason, &state) }
    let losing: Effect<Action> = .merge(
      leaveAttach(&state, photosLost: "the connection closed first"), answerWaiting(.notReached(rest.reason), &state),
      cutOff(&state), leaveLink(&state))
    state.resting[link.mac] = state.resting[link.mac] ?? rest
    return .merge(losing, settle(&state))
  }

  func take(_ open: OpenAttach, _ state: inout State) -> Effect<Action> {
    guard let attach = state.attach, attach.number == open.number, attach.open == nil else { return .none }
    state.attach?.open = open
    return .none
  }

  func take(_ over: AttachOver, _ state: inout State) -> Effect<Action> {
    guard let attach = state.attach, attach.number == over.number else { return .none }
    let error: any Error =
      switch over.reason {
      case .notOpened(let error): error
      case .ended(.ended): AttachEnded(errorDescription: "The session on the Mac ended.")
      case .ended(.failed): KageSSHError.closed
      case .ended(.refused(let reason)): AttachEnded(errorDescription: reason)
      }
    state.resting[attach.target.mac] = rest(after: error, on: attach.target.mac, state)
    return leaveAttach(&state, photosLost: "typing into its session ended first")
  }

  func finish(
    _ action: TypingAction.ID, _ result: Result<KageSSHOutput, any Error>, _ state: inout State
  ) -> Effect<Action> {
    guard state.running.contains(where: { $0.id == action }) else { return .none }
    state.sending.removeAll { $0.action.id == action }
    return .merge(answer(action, result), settle(&state))
  }

  private struct AttachEnded: LocalizedError {
    var errorDescription: String?
  }

  private static func cannotSign(_ error: any Error) -> Bool {
    if case KageSSHError.keyUnusable = error { return true }
    return error is KeyUnusable
  }

  static func viewOnly(on mac: String) -> String {
    "Typing is off for this device on \(mac). To allow it, open Kage on that Mac and choose Settings → iPhone & iPad."
  }

  private func rest(after error: any Error, on mac: PairedMac.ID, _ state: State) -> Rest {
    let name = state.surroundings.macs[mac]?.name ?? "this Mac"
    let said = (error as? any LocalizedError)?.errorDescription
    switch error {
    case KageSSHError.notAccepted,
      _ where said == DeviceGateRefusal.needsTypingKey.message:
      return Rest(kind: .refused, reason: Self.viewOnly(on: name))
    case _ where said == DeviceGateRefusal.unknownAction.message:
      return Rest(kind: .refused, reason: "Update Kage on \(name) to type from this device.")
    case _ where Self.cannotSign(error):
      return Rest(
        kind: .paused,
        reason: "This device couldn't use its typing key. If Face ID or Touch ID was set up again since pairing, "
          + "forget every Mac on this device and pair again.")
    case KageSSHError.closed: return Rest(kind: .paused, reason: "The Mac closed the typing connection.")
    default: return Rest(kind: .paused, reason: said ?? "The Mac closed the typing connection.")
    }
  }

  private func keepLink(_ number: Int, to endpoint: MacEndpoint, _ pass: BiometricPass) -> Effect<Action> {
    .run { [deviceKeys, macLink] send in
      let link: MacLink
      do {
        link = try await macLink.open(endpoint, try await Self.typingKey(deviceKeys, pass))
      } catch {
        return await Self.sendThoughCancelled(.linkGone(number, error), send)
      }
      await send(.linkOpened(MacConnectionFeature.OpenLink(generation: number, link: link)))
      await withTaskCancellationHandler {
        await link.closed()
      } onCancel: {
        Task { await link.close() }
      }
      await Self.sendThoughCancelled(.linkGone(number, nil), send)
    }
    .cancellable(id: CancelID.link(number))
  }

  private func keepAttach(_ number: Int, to session: String, over link: MacLink) -> Effect<Action> {
    .run { send in
      let attachment = try await link.type(session)
      await send(.attachOpened(OpenAttach(number: number, attachment: attachment)))
      let end = await withTaskCancellationHandler {
        await attachment.end()
      } onCancel: {
        attachment.close()
      }
      await send(.attachOver(AttachOver(number: number, reason: .ended(end))))
    } catch: { error, send in
      await send(.attachOver(AttachOver(number: number, reason: .notOpened(error))))
    }
    .cancellable(id: CancelID.attach(number))
  }

  private struct KeyUnusable: Error {}

  private static func typingKey(_ keys: DeviceKeysClient, _ pass: BiometricPass) async throws -> NIOSSHPrivateKey {
    let key: NIOSSHPrivateKey
    do {
      key = try await keys.unlocked(pass).typing.signingKey
    } catch {
      throw KeyUnusable()
    }
    try Task.checkCancellation()
    return key
  }

  private static func sendThoughCancelled(_ action: Action, _ send: Send<Action>) async {
    await Task { await send(action) }.value
  }
}

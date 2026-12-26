// 080 수신거부 전화를 대신 걸고, 통화 소리만 듣고, 버튼을 누르고, 끊는다.
// 마이크는 쓰지 않는다. 전화를 맡는 com.apple.avconferenced가 내는 소리만 듣고, 받아쓰기는 이 맥 안에서 한다.
import AVFoundation
import Cocoa
import CoreAudio
import Speech

setvbuf(stdout, nil, _IOLBF, 0)
func say(_ k: String, _ v: [String: Any] = [:]) {
  var o = v; o["event"] = k
  if let d = try? JSONSerialization.data(withJSONObject: o, options: [.sortedKeys, .withoutEscapingSlashes]) { print(String(data: d, encoding: .utf8)!) }
}
func fatal(_ m: String, _ c: Int32 = 1) -> Never { say("error", ["message": m]); exit(c) }

// MARK: 화면 누르기
struct AX {
  let e: AXUIElement
  func raw(_ k: String) -> CFTypeRef? { var v: CFTypeRef?; AXUIElementCopyAttributeValue(e, k as CFString, &v); return v }
  func str(_ k: String) -> String { (raw(k) as? String) ?? "" }
  var kids: [AX] { ((raw("AXChildren") as? [AXUIElement]) ?? []).map(AX.init) }
  var labels: [String] { ["AXTitle", "AXDescription", "AXIdentifier"].map(str) }
  func all(_ d: Int = 0) -> [AX] { d > 24 ? [] : [self] + kids.flatMap { $0.all(d + 1) } }
  @discardableResult func press() -> Bool { AXUIElementPerformAction(e, "AXPress" as CFString) == .success }
  func set(_ s: String) { AXUIElementSetAttributeValue(e, "AXValue" as CFString, s as CFTypeRef) }
  static func app(_ id: String) -> AX? { NSRunningApplication.runningApplications(withBundleIdentifier: id).first.map { AX(e: AXUIElementCreateApplication($0.processIdentifier)) } }
  func button(_ names: [String]) -> AX? { all().first { b in ["AXButton", "AXCheckBox"].contains(b.str("AXRole")) && b.labels.contains { names.contains($0) } } }
}
var target = "" // 내가 건 080 번호
/// 내가 건 080 통화 창. 사용자의 다른 통화는 건드리지 않는다.
func callWindow() -> AX? { anyCall().flatMap { w in !target.isEmpty && w.all().contains { $0.labels.contains { $0.filter(\.isNumber).hasPrefix(target) } } ? w : nil } }
/// 통화 중에 오른쪽 위에 뜨는 창. 화면 크기에 상관없이 찾는다.
func anyCall() -> AX? {
  guard let nc = AX.app("com.apple.notificationcenterui") else { return nil }
  let end = ["종료", "End", "end"]
  for w in nc.kids where w.button(end) != nil { return w }
  // 창 목록에 안 나오면 오른쪽 위를 훑는다
  guard let s = NSScreen.main?.frame else { return nil }
  for dx in stride(from: 60.0, through: 340.0, by: 40) { for y in [60.0, 90, 130, 200] {
    var h: AXUIElement?; AXUIElementCopyElementAtPosition(AXUIElementCreateSystemWide(), Float(s.width - dx), Float(y), &h)
    guard var x = h else { continue }; var p: pid_t = 0; AXUIElementGetPid(x, &p)
    guard NSRunningApplication(processIdentifier: p)?.bundleIdentifier == "com.apple.notificationcenterui" else { continue }
    while let q = AX(e: x).raw("AXParent"), AX(e: q as! AXUIElement).str("AXRole") != "AXApplication" { x = q as! AXUIElement }
    if AX(e: x).button(end) != nil { return AX(e: x) } } }
  return nil
}
func padKey(_ w: AX, _ c: Character) -> AX? { w.all().first { b in b.str("AXRole") == "AXButton" && b.str("AXDescription").replacingOccurrences(of: " ", with: "").split(separator: ",").first.map(String.init) == String(c) } }
func typeKeys(_ keys: String) -> Bool {
  guard let w = callWindow() else { return false }
  if padKey(w, "1") == nil { w.button(["키패드", "Keypad"])?.press(); usleep(400_000) }
  for c in keys { guard let w = callWindow(), let k = padKey(w, c), k.press() else { return false }; usleep(230_000) }
  return true
}
func hangUp() { callWindow()?.button(["종료", "End", "end"])?.press() }
func dial(_ n: String) -> String? {
  if anyCall() != nil { return "이미 통화 중이에요" }
  target = n
  let id = "com.apple.mobilephone"
  guard let u = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) else { return "전화 앱이 없어요. macOS 26 이상이 필요해요" }
  let c = NSWorkspace.OpenConfiguration(); c.activates = false; NSWorkspace.shared.openApplication(at: u, configuration: c)
  for _ in 0..<12 {
    usleep(500_000); guard let p = AX.app(id) else { continue }
    var pop = p.all().first { $0.str("AXRole") == "AXPopover" }
    if pop == nil { p.button(["키패드", "Keypad"])?.press(); usleep(700_000); pop = p.all().first { $0.str("AXRole") == "AXPopover" } }
    guard let f = pop?.all().first(where: { $0.str("AXRole") == "AXTextField" }) else { continue }
    f.set(n); usleep(500_000)
    guard f.str("AXValue").filter(\.isNumber) == n else { continue } // 화면에 적힌 번호가 맞을 때만 건다
    guard let b = pop?.button(["통화", "Call"]), b.press() else { continue }
    return nil
  }
  return "전화 앱에서 번호를 넣지 못했어요"
}

// MARK: 통화 소리만 듣기
final class CallAudio {
  private var tap = AudioObjectID(kAudioObjectUnknown), agg = AudioObjectID(kAudioObjectUnknown), proc: AudioDeviceIOProcID?
  var onBuffer: ((AVAudioPCMBuffer) -> Void)?
  static func addr(_ s: AudioObjectPropertySelector) -> AudioObjectPropertyAddress { .init(mSelector: s, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain) }
  /// 전화를 맡는 프로세스. 통화 소리가 나기 전에는 없을 수 있다.
  static func phone() -> [AudioObjectID] {
    var a = addr(kAudioHardwarePropertyProcessObjectList), n: UInt32 = 0
    let sys = AudioObjectID(kAudioObjectSystemObject)
    guard AudioObjectGetPropertyDataSize(sys, &a, 0, nil, &n) == noErr else { return [] }
    var ids = [AudioObjectID](repeating: 0, count: Int(n) / 4); guard AudioObjectGetPropertyData(sys, &a, 0, nil, &n, &ids) == noErr else { return [] }
    return ids.filter { id in var b = addr(kAudioProcessPropertyBundleID), z = UInt32(MemoryLayout<CFString?>.size); var s: Unmanaged<CFString>?
      guard AudioObjectGetPropertyData(id, &b, 0, nil, &z, &s) == noErr, let v = s?.takeRetainedValue() as String? else { return false }
      return v == "com.apple.avconferenced" }
  }
  func start(_ ids: [AudioObjectID]) throws {
    func ck(_ s: OSStatus, _ w: String) throws { if s != noErr { throw NSError(domain: w, code: Int(s)) } }
    let d = CATapDescription(monoMixdownOfProcesses: ids); d.isPrivate = true; d.muteBehavior = .unmuted; d.name = "ad-sms-optout"
    try ck(AudioHardwareCreateProcessTap(d, &tap), "tap")
    var a = CallAudio.addr(kAudioTapPropertyFormat), f = AudioStreamBasicDescription(), n = UInt32(MemoryLayout<AudioStreamBasicDescription>.size)
    try ck(AudioObjectGetPropertyData(tap, &a, 0, nil, &n, &f), "format")
    try ck(AudioHardwareCreateAggregateDevice([kAudioAggregateDeviceNameKey: "ad-sms-optout", kAudioAggregateDeviceUIDKey: UUID().uuidString, kAudioAggregateDeviceIsPrivateKey: true,
      kAudioAggregateDeviceTapAutoStartKey: true, kAudioAggregateDeviceTapListKey: [[kAudioSubTapUIDKey: d.uuid.uuidString, kAudioSubTapDriftCompensationKey: true]]] as CFDictionary, &agg), "aggregate")
    guard let fmt = AVAudioFormat(streamDescription: &f) else { throw NSError(domain: "format", code: 0) }
    try ck(AudioDeviceCreateIOProcIDWithBlock(&proc, agg, DispatchQueue(label: "call-audio")) { [weak self] _, input, _, _, _ in
      guard let b = AVAudioPCMBuffer(pcmFormat: fmt, bufferListNoCopy: input), let c = b.copy() as? AVAudioPCMBuffer else { return }; self?.onBuffer?(c) }, "io")
    try ck(AudioDeviceStart(agg, proc), "start")
  }
  func stop() { if agg != kAudioObjectUnknown { AudioDeviceStop(agg, proc); if let p = proc { AudioDeviceDestroyIOProcID(agg, p) }; AudioHardwareDestroyAggregateDevice(agg) }; if tap != kAudioObjectUnknown { AudioHardwareDestroyProcessTap(tap) }; agg = 0; tap = 0; proc = nil }
}

// MARK: 받아쓰기
actor Words {
  struct W { let t: Double; let s: String }
  private var fixed: [W] = [], live: [W] = []; private(set) var last = Date()
  func put(_ r: SpeechTranscriber.Result) {
    var w: [W] = []; for x in r.text.runs { w.append(W(t: x.audioTimeRange?.start.seconds ?? r.range.start.seconds, s: String(r.text[x.range].characters))) }
    if w.map(\.s) != live.map(\.s) { last = Date() }
    if r.isFinal { fixed += w; live = [] } else { live = w } }
  func after(_ t: Double) -> String { (fixed + live).filter { $0.t >= t }.map(\.s).joined() }
  var quiet: Double { Date().timeIntervalSince(last) }
}
final class Ear {
  let words = Words(); private let tr: SpeechTranscriber, an: SpeechAnalyzer; private var fmt: AVAudioFormat!, conv: AVAudioConverter?
  private let feed: AsyncStream<AnalyzerInput>, push: AsyncStream<AnalyzerInput>.Continuation
  private(set) var seconds = 0.0, peak: Float = 0
  init() { tr = SpeechTranscriber(locale: Locale(identifier: "ko-KR"), preset: .timeIndexedProgressiveTranscription); an = SpeechAnalyzer(modules: [tr]); (feed, push) = AsyncStream.makeStream() }
  static func prepare() async throws { let t = SpeechTranscriber(locale: Locale(identifier: "ko-KR"), preset: .transcription); if let q = try await AssetInventory.assetInstallationRequest(supporting: [t]) { try await q.downloadAndInstall() } }
  func start() async throws {
    fmt = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [tr])
    let c = AnalysisContext(); c.contextualStrings[.general] = ["수신거부", "무료 수신거부", "우물정자", "별표", "샵 버튼", "1번", "2번", "수신거부가 정상적으로 처리되었습니다"]; try await an.setContext(c)
    Task { do { for try await r in tr.results { await words.put(r) } } catch { say("stt", ["message": "\(error)"]) } }
    try await an.start(inputSequence: feed) }
  func hear(_ b: AVAudioPCMBuffer) {
    if conv == nil { conv = AVAudioConverter(from: b.format, to: fmt) }
    guard let conv, let o = AVAudioPCMBuffer(pcmFormat: fmt, frameCapacity: AVAudioFrameCount(Double(b.frameLength) * fmt.sampleRate / b.format.sampleRate) + 64) else { return }
    if let p = b.floatChannelData?[0] { for i in 0..<Int(b.frameLength) { peak = max(peak, abs(p[i])) } }
    var fed = false; conv.convert(to: o, error: nil) { _, s in if fed { s.pointee = .noDataNow; return nil }; fed = true; s.pointee = .haveData; return b }
    guard o.frameLength > 0 else { return }; seconds += Double(o.frameLength) / fmt.sampleRate; push.yield(AnalyzerInput(buffer: o)) }
  func finish() async { push.finish(); try? await an.finalizeAndFinishThroughEndOfInput() }
}

// MARK: 한 통화
struct Outcome { var result: String, note: String, steps: [[String: Any]], heard: String }
func converse(_ ear: Ear, me: String, code: String, limit: Double, alive: () -> Bool, press: (String) -> Bool, tick: () async -> Bool) async -> Outcome {
  var j = Judge(me: me, code: code), from = 0.0, steps: [[String: Any]] = [], shown = ""
  func hide(_ s: String) -> String { var x = s; if !me.isEmpty { x = x.replacingOccurrences(of: me, with: "{번호}") }; if !code.isEmpty { x = x.replacingOccurrences(of: code, with: "{인증번호}") }
    return x.replacingOccurrences(of: "0?1[0-9][- ]?\\d{3,4}[- ]?\\d{4}", with: "{번호}", options: .regularExpression) }
  func out(_ r: String, _ n: String) async -> Outcome { Outcome(result: r, note: hide(n), steps: steps, heard: hide(await ear.words.after(0))) }
  var gone = 0
  while ear.seconds < limit {
    let more = await tick(); let t = await ear.words.after(from), q = await ear.words.quiet
    if t != shown { shown = t; say("heard", ["at": (ear.seconds * 10).rounded() / 10, "text": hide(t)]) }
    switch j.next(t, quiet: q) {
    case .done(let r): return await out(r, String(t.suffix(70)))
    case .stop(let r): return await out("사람이 해야 함", r)
    case .fail(let r): return await out("실패", r)
    case .press(let id, let k):
      let at = (ear.seconds * 10).rounded() / 10
      guard press(k) else { if !alive() { break }; return await out("실패", "버튼을 누르지 못했어요") }
      j.used.append(id); if id == "거부" { j.menuKey = k }; steps.append(["id": id, "keys": hide(k), "at": at]); from = ear.seconds; say("press", ["id": id, "keys": hide(k), "at": at])
    case .listen: break }
    gone = alive() ? 0 : gone + 1; if gone >= 4 || !more { break }
  }
  try? await Task.sleep(for: .seconds(1.5)) // 끊기 직전 말까지 받아쓴다
  let t = await ear.words.after(from); if case .done(let r) = j.next(t, quiet: 9) { return await out(r, String(t.suffix(70))) }
  return await out("확인 필요", t.isEmpty ? "안내를 듣지 못했어요" : String(t.suffix(70)))
}
func report(_ n: String, _ o: Outcome, _ sec: Double) { say("result", ["number": n, "result": o.result, "note": o.note, "steps": o.steps, "heard": o.heard, "seconds": sec.rounded()]) }

func opt(_ k: String) -> String { let a = CommandLine.arguments; guard let i = a.firstIndex(of: "--" + k), i + 1 < a.count else { return "" }; return a[i + 1] }

var signals: [DispatchSourceSignal] = []
func runCall() async {
  // 도중에 꺼져도 전화를 남겨 두지 않는다
  for g in [SIGTERM, SIGINT, SIGHUP] { signal(g, SIG_IGN); let s = DispatchSource.makeSignalSource(signal: g, queue: .global()); s.setEventHandler { hangUp(); exit(5) }; s.resume(); signals.append(s) }
  DispatchQueue.global().asyncAfter(deadline: .now() + 150) { hangUp(); fatal("너무 오래 걸려서 끊었어요") }
  let n = opt("number").filter(\.isNumber), me = (try? String(contentsOfFile: opt("me-file"), encoding: .utf8))?.filter(\.isNumber) ?? ""
  guard n.hasPrefix("080"), (10...11).contains(n.count) else { fatal("080 번호에만 걸어요") } // 유료 번호와 일반 번호에는 걸지 않는다
  guard AXIsProcessTrusted() else { fatal("손쉬운 사용 권한이 없어요", 3) }
  let ear = Ear(); do { try await ear.start() } catch { fatal("받아쓰기를 켜지 못했어요: \(error.localizedDescription)") }
  if let e = dial(n) { fatal(e) }
  let t0 = Date(); say("dialed", ["number": n])
  let a = CallAudio(); a.onBuffer = { ear.hear($0) }; var on = false
  for _ in 0..<100 { let ids = CallAudio.phone(); if !ids.isEmpty { do { try a.start(ids); on = true } catch { hangUp(); fatal("통화 소리를 듣지 못했어요: \(error)", 4) }; break }; try? await Task.sleep(for: .milliseconds(200)) }
  guard on else { hangUp(); fatal("20초 동안 전화가 연결되지 않았어요") }
  for _ in 0..<50 where callWindow() == nil { try? await Task.sleep(for: .milliseconds(400)) }
  guard callWindow() != nil else { a.stop(); fatal("아이폰에서 전화가 바로 끊겼어요. 아이폰으로 직접 걸어서 전화가 되는지 봐 주세요. 맥에 통화 창이 아예 안 떴다면 같은 와이파이인지 봐 주세요") }
  say("listening", ["at": (Date().timeIntervalSince(t0) * 10).rounded() / 10])
  let o = await converse(ear, me: me, code: opt("code"), limit: Double(opt("limit")) ?? 100, alive: { callWindow() != nil }, press: typeKeys, tick: { try? await Task.sleep(for: .milliseconds(200)); return Date().timeIntervalSince(t0) < 130 })
  try? await Task.sleep(for: .seconds(1)); hangUp(); a.stop()
  if ear.peak == 0, Date().timeIntervalSince(t0) < 15 { fatal("아이폰에서 전화가 바로 끊겼어요. 아이폰으로 직접 걸어서 전화가 되는지 봐 주세요") }
  if ear.peak == 0 { fatal("소리가 전혀 안 들렸어요. 시스템 오디오 녹음 권한을 확인해 주세요", 4) }
  report(n, o, Date().timeIntervalSince(t0)); exit(0)
}
/// 녹음 파일로 연습한다. 전화를 걸지 않는다.
func runReplay() async {
  let ear = Ear(); do { try await Ear.prepare(); try await ear.start() } catch { fatal("\(error)") }
  guard let f = try? AVAudioFile(forReading: URL(fileURLWithPath: opt("file"))) else { fatal("파일을 열지 못했어요") }
  let speed = Double(opt("speed")) ?? 4, step = AVAudioFrameCount(f.processingFormat.sampleRate / 5)
  let o = await converse(ear, me: opt("me").isEmpty ? "01012345678" : opt("me"), code: opt("code"), limit: 300, alive: { true }, press: { _ in true }, tick: {
    guard let b = AVAudioPCMBuffer(pcmFormat: f.processingFormat, frameCapacity: step), (try? f.read(into: b, frameCount: step)) != nil, b.frameLength > 0 else { return false }
    ear.hear(b); try? await Task.sleep(for: .milliseconds(Int(200 / speed))); return true })
  report("replay", o, ear.seconds); exit(0)
}
func runSetup() async {
  let ax = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
  var stt = false; do { try await Ear.prepare(); stt = await SpeechTranscriber.installedLocales.contains { $0.identifier(.bcp47).hasPrefix("ko") } } catch {}
  // 소리 권한은 한 번 들어 봐야 물어본다
  let a = CallAudio(); var tapErr = ""; do { try a.start([]) } catch { tapErr = "\(error)" }; try? await Task.sleep(for: .seconds(2)); a.stop()
  say("setup", ["손쉬운 사용": ax, "한국어 받아쓰기": stt, "전화 앱": NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.mobilephone") != nil, "소리 듣기 오류": tapErr]); exit(0)
}
let app = NSApplication.shared; app.setActivationPolicy(.accessory)
Task { switch CommandLine.arguments.dropFirst().first { case "call": await runCall(); case "replay": await runReplay(); case "setup": await runSetup(); default: fatal("call | replay | setup") } }
app.run()

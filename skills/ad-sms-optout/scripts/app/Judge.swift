import Foundation

/// 안내를 듣고 무엇을 할지 정한다. 문구에 근거가 있을 때만 누른다.
enum Act: Equatable { case listen, press(id: String, keys: String), done(String), fail(String), stop(String) }

struct Judge {
  var me: String        // 내 휴대폰 번호. 비어 있으면 번호를 눌러야 하는 곳에서 멈춘다
  var code: String      // 문자에 적힌 인증번호나 식별번호
  var used: [String] = []
  var menuKey = ""      // 거부 메뉴에서 처음 누른 숫자. 다시 눌러도 이 숫자만 누른다

  func re(_ p: String, _ s: String) -> [String]? {
    guard let r = try? NSRegularExpression(pattern: p), let m = r.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)) else { return nil }
    return (0..<m.numberOfRanges).map { Range(m.range(at: $0), in: s).map { String(s[$0]) } ?? "" }
  }
  func has(_ p: String, _ s: String) -> Bool { re(p, s) != nil }

  /// 받아쓰기가 자주 틀리는 말을 맞춘다. 전부 실제 통화에서 나온 것이다.
  static func fix(_ s: String) -> String {
    var t = s.components(separatedBy: .whitespacesAndNewlines).joined()
    for (p, r) in [("(수|추)(신|식|심)(거|과|가|검)?(부|분|문|북|구)(?!호|자)", "수신거부"), ("(마지면|마시면|맞으시면|마치면)", "맞으면"), ("일번", "1번"), ("이번(?=을|를|$)", "2번"),
                   ("(샵|샷|샾|[가-힣]물정(자|차|체|세)?|우문정(자|체)?)", "#"), ("별표", "*")] {
      t = t.replacingOccurrences(of: p, with: r, options: .regularExpression)
    }
    // "완료 멘트를 확인하신 후 끊어 주세요"는 완료가 아니라 안내다
    return t.replacingOccurrences(of: "[^.]*멘트[^.]*\\.?", with: "", options: .regularExpression)
  }

  /// heard: 마지막으로 누른 뒤에 들린 말, quiet: 말이 멈춘 지 몇 초
  func next(_ heard: String, quiet: Double) -> Act {
    let t = Judge.fix(heard)
    if has("실패하였|횟수를?초과|이용할수없|없는번호|하였습니다\\.?잠시후다시", t) { return .fail(String(t.suffix(60))) }
    if has("이미[^.]{0,14}(되어|된|있습니다)", t) { return .done("이미 등록") }
    if has("(거부|등록|요청|철회)[^.]{0,30}(처리|등록|접수|완료|거부)(되었|됐|되셨)|정상(적으로)?(처리|등록|접수|완료)(되었|됐)|수신거부(되었|됐)", t) { return .done("완료") }
    // 완료 안내는 거의 다 "○년 ○월 ○일 수신거부가 정상 처리되었습니다"로 끝난다. 몇 글자 틀리게 들려도 알아본다
    if has("\\d(년|연)\\d{1,2}월\\d{1,2}일[^.]{0,45}(수신거부|정상|정산)[^.]{0,18}(되었|된|됐|처리|완료)|\\d월\\d{1,2}일[^.]{0,20}정상적", t) { return .done("완료") }
    if has("링크를?[^.]{0,12}(발송|전송|보내)", t) && has("철회|거부", t) && !has("번을?(누|눌)", t) { return .stop("링크를 문자로 보내 준다고 함") }
    if has("생년월일|주민등록|비밀번호|카드번호", t) { return .stop("개인정보를 물어봄") }
    func n(_ id: String) -> Int { used.filter { $0 == id }.count }
    func press(_ id: String, _ k: String, max: Int = 2) -> Act { n(id) < max ? .press(id: id, keys: k) : .listen }
    if let m = re("맞으면(\\d)번", t) { return press("확인", m[1]) }
    if n("번호") > 0, let m = re("수신거부를?(등록|신청)?(은|는|하시려면|하려면|원하시면)(\\d)번", t) { return press("등록", m[3], max: 1) }
    // 번호를 넣는 곳: 끝에 *나 #이 붙는지까지 듣고 누른다
    let tail = { (s: String) -> String? in
      if let m = self.re("(누르|눌러|입력)[^.]{0,20}([#*])|([#*])(버튼)?을?(누르|눌러)", s) { return m[2].isEmpty ? m[3] : m[2] }
      return quiet > 2.5 ? "" : nil }
    if let m = re("(인증|식별)번호.*", t), has("입력|누르|눌러", m[0]) {
      if code.isEmpty { return .stop("문자에 있는 인증번호가 필요함") }
      if let e = tail(m[0]) { return press("인증번호", code + e) }; return .listen }
    if let m = re("(휴대폰|휴대전화|핸드폰|전화|거부하실|거부할)번호[^.]{0,4}(를|와|을).*", t), has("입력|누르|눌러", m[0]) {
      if me.isEmpty { return .stop("내 번호를 눌러야 하는 곳") }
      if let e = tail(m[0]) { return press("번호", me + e) }; return .listen }
    if let k = menu(t), menuKey.isEmpty || menuKey == k { return press("거부", k) }
    return .listen
  }
  /// "수신거부는 N번"을 찾는다. 이메일, 우편물, 광고 전화, 다른 번호, 해제 메뉴는 고르지 않는다.
  func menu(_ t: String) -> String? {
    if let m = re("(문자|문자메시지|메시지)(수신거부|수)[^번\\d.]{0,6}(\\d)번", t) { return m[3] } // "문자는 1번, 메일은 2번"이면 문자를 고른다
    guard let r = try? NSRegularExpression(pattern: "수신거부(는|은|를?원하시면|를?원하시는경우|를?하시려면|를?하시면|신청은|등록은|를신청하시려면|를등록하시려면)(\\d)번") else { return nil }
    for m in r.matches(in: t, range: NSRange(t.startIndex..., in: t)) {
      let a = Range(m.range, in: t)!, before = String(t[..<a.lowerBound].suffix(16)), clause = before.components(separatedBy: CharacterSet(charactersIn: ".,번")).last ?? before
      if has("메일|우편|다른|해제|동의|팩스|광고성?전화|전화광고", before.contains("다른번호") ? before : clause) { continue }
      return String(t[Range(m.range(at: 2), in: t)!])
    }
    return nil
  }
}

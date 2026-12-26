// swiftc -parse-as-library -swift-version 5 scripts/app/Judge.swift tests/judge_test.swift -o /tmp/judge_test && /tmp/judge_test
@main struct T { static func main() {
  let me = "01012345678"; var n = 0
  func eq(_ heard: String, _ want: Act, used: [String] = [], code: String = "", me: String = me, quiet: Double = 0, key: String = "") {
    var j = Judge(me: me, code: code); j.used = used; j.menuKey = key; let got = j.next(heard, quiet: quiet); n += 1
    if got != want { fatalError("\(heard)\n  나온 답 \(got)\n  맞는 답 \(want)") } }
  // 메뉴
  eq("광고성 문자메시지 수신거부는 1번 광고성 이메일 수신거부는 2번", .press(id: "거부", keys: "1"))
  eq("광고 메일 수신거부는 2번 광고 우편물 수신거부는 3번", .listen)
  eq("광고 문자메시지 수가 1번 광고 이메일 수신거부를 2번 광고성 우편물 수신거부는 3번 광고성 전화 수신 거부는 4번", .press(id: "거부", keys: "1")) // 실제 통화에서 4번을 눌렀던 문구
  eq("광고성 우편물 수신거부는 3번 광고성 전화 수신 거부는 4번", .listen)
  eq("전화하신 휴대폰 번호로 수신거부를 하시려면 1번", .press(id: "거부", keys: "1"))
  eq("다른 번호로 수신거부를 원하시면 2번", .listen)
  eq("번호를 수신거부하시려면 2번을 눌러 주세요", .listen, used: ["거부"], key: "1")
  eq("수신거부 해제는 2번", .listen)
  eq("상담원 연결은 0번", .listen)
  // 번호를 넣는 곳: 끝에 무엇을 누르는지까지 듣는다
  eq("손님의 휴대폰 번호와", .listen)
  eq("손님의 휴대폰 번호와 샷버튼을 눌러 주십시오", .press(id: "번호", keys: me + "#"))
  eq("수신거부하실 번호를 입력하시고 공물정자를 눌러 주세요", .press(id: "번호", keys: me + "#"))
  eq("휴대폰 번호를 입력하시고 별표를 눌러 주세요", .press(id: "번호", keys: me + "*"))
  eq("휴대폰 번호를 입력해 주세요", .listen, quiet: 1)
  eq("휴대폰 번호를 입력해 주세요", .press(id: "번호", keys: me), quiet: 3)
  eq("휴대폰 번호와 샵 버튼을 눌러 주세요", .stop("내 번호를 눌러야 하는 곳"), me: "")
  eq("메시지 하단에 있는 인증번호를 입력하신 후 우물정자를 눌러", .press(id: "인증번호", keys: "4821#"), code: "4821")
  eq("메시지 하단에 있는 인증번호를 입력하신 후 우물정자를 눌러", .stop("문자에 있는 인증번호가 필요함"))
  eq("입력하신 번호가 맞으시면 1번 틀리면 2번", .press(id: "확인", keys: "1"))
  eq("수신거부를 등록하시려면 1번 직원 연결은 0번", .press(id: "등록", keys: "1"), used: ["거부", "번호"])
  eq("수신거부를 등록하시려면 1번 직원 연결은 0번", .listen, used: ["거부", "번호", "등록"]) // 두 번 누르면 완료 안내가 끊긴다
  // 끝
  eq("2026년 12월 26일 수신 과부가 정상적으로 처리되었습니다", .done("완료"))
  eq("수신거부가 등록되었습니다", .done("완료"))
  eq("이미 거부되어 있습니다", .done("이미 등록"))
  eq("수신거부 정상 등록 완료 멘트를 확인하신 후 끊어 주시기 바랍니다", .listen)
  eq("철회하실 수 있는 링크를 메시지로 발송해 드리겠습니다", .stop("링크를 문자로 보내 준다고 함"))
  eq("생년월일 여섯 자리를 입력해 주세요", .stop("개인정보를 물어봄"))
  var j = Judge(me: me, code: ""); j.used = []; if case .fail = j.next("시스템 사유로 인해 실패하였습니다", quiet: 0) { n += 1 } else { fatalError("실패를 못 알아봄") }
  print("통과", n)
} }

#!/usr/bin/env python3
"""광고 문자에서 080 수신거부 번호를 모으고, 고른 곳에 전화해 거부한다.

  optout.py setup               앱을 만들고 권한을 확인한다
  optout.py me 01012345678      내 번호를 이 맥에만 저장한다 (번호를 눌러야 하는 곳에서 쓴다)
  optout.py list [--days 183]   거부할 수 있는 곳을 보여 준다. 전화하지 않는다
  optout.py call 1 3 5          고른 곳에 무엇을 할지 보여 준다. 전화하지 않는다
  optout.py call 1 3 5 --go     실제로 전화한다 (all이면 상담 중인 곳을 빼고 전부)
  optout.py log                 지금까지의 결과
"""
import argparse, collections, datetime, json, os, re, sqlite3, subprocess, sys, tempfile, time
from pathlib import Path

HERE = Path(__file__).resolve().parent
HOME = Path(os.environ.get("OPTOUT_HOME", Path.home() / ".ad-sms-optout"))
DB = Path(os.environ.get("OPTOUT_DB", Path.home() / "Library/Messages/chat.db"))
APP = Path.home() / "Applications/AdSmsOptout.app"
DONE = ("완료", "이미 등록")

NUM = re.compile(r"(?<!\d)080[-\s.)]*\d{3,4}[-\s.]*\d{4}(?!\d)")
WORD = re.compile(r"거부|철회|원하지\s*않|수신\s*(차단|해지)")
AFTER = re.compile(r"^[\s☎]*[(\[]?\s*(무료)?\s*(수신)?\s*거부(?![^\n]{0,8}080)")
CODE = re.compile(r"^[\s)\]:,/(*※☎]*(?:인증\s*번호|인증\s*코드|인증|식별\s*번호)\s*[:：]?\s*(\d{4,8})(?!\d)")
WARN = re.compile(r"[^.\n※]*거부[^.\n]{0,30}(예약|중요|안내)[^.\n]*(못|않|제한|수신되지|받)[^.\n]*")
digits = lambda s: re.sub(r"\D", "", s or "")


def find(text):
    """수신거부 문구가 붙은 080 번호만 뽑는다. 고객센터 번호는 뺀다."""
    out, prev = [], 0
    for m in NUM.finditer(text or ""):
        before, after = text[max(prev, m.start() - 25):m.start()], text[m.end():m.end() + 30]
        prev = m.end()
        if WORD.search(before) or AFTER.match(after):
            c = CODE.match(after)
            out.append((digits(m.group()), c.group(1) if c else ""))
    return out


def name(text):
    """광고 첫머리에서 보낸 곳을 짐작한다. 인사말과 받는 사람 이름은 건너뛴다."""
    s = re.sub(r"\[Web발신\]|\(광고\)|\ufffc|\(제목[^)]*\)", "", text).strip()
    m = re.match(r"^[\[<【(]\s*([^\]>】)\n]{2,20})[\]>】)]", s)
    if m:
        return m.group(1).strip()
    for part in re.split(r"[\n,.!~♥★▶■【】\[\]🏠]|안녕하세요", s):
        part = part.strip(" :-|ㅣ")
        if len(part) > 1 and not re.search(r"(고객|회원|\S)님$|^안녕", part):
            return part[:18].strip()
    return "이름 모름"


def body(text, blob):
    """메시지 앱은 본문을 두 가지로 저장한다."""
    if text or not blob:
        return text or ""
    try:
        b = blob[blob.index(b"NSString") + 8:]
        j = b.index(b"+") + 1
        n, j = b[j], j + 1
        if n == 0x81:
            n, j = int.from_bytes(b[j:j + 2], "little"), j + 2
        elif n == 0x82:
            n, j = int.from_bytes(b[j:j + 4], "little"), j + 4
        return b[j:j + n].decode("utf-8", "ignore")
    except (ValueError, IndexError):
        return ""


def load(path, default):
    try:
        return json.loads(path.read_text())
    except (OSError, ValueError):
        return default


def save(path, data):
    HOME.mkdir(mode=0o700, exist_ok=True)
    tmp = path.with_suffix(".tmp")
    with open(os.open(tmp, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600), "w") as f:
        json.dump(data, f, ensure_ascii=False, indent=1)
    os.replace(tmp, path)


def scan(days):
    if not DB.exists():
        sys.exit("메시지 기록이 없어요. 맥 메시지 앱에 아이폰과 같은 계정으로 로그인했는지 봐 주세요")
    try:
        c = sqlite3.connect(f"file:{DB}?mode=ro", uri=True)
        rows = c.execute("""select m.date/1000000000+978307200, m.is_from_me, m.text, m.attributedBody, coalesce(h.id,'')
            from message m left join handle h on h.rowid=m.handle_id where m.date/1000000000+978307200 > ? order by m.date""",
                         (time.time() - days * 86400,)).fetchall()
    except sqlite3.OperationalError:
        sys.exit("문자를 읽을 수 없어요. 시스템 설정 > 개인정보 보호 및 보안 > 전체 디스크 접근 권한에서 지금 쓰는 터미널을 켜고 다시 열어 주세요")
    mine = collections.Counter(h for _, me, _, _, h in rows if me and h)
    seen, notes = {}, load(HERE.parent / "references/brands.json", {})
    for t, me, text, blob, h in rows:
        if me:
            continue
        s = body(text, blob)
        for n, code in find(s):
            i = seen.setdefault(n, {"number": n, "count": 0, "code": "", "talk": False, "warn": ""})
            i["count"] += 1
            i.update(name=notes.get(n, {}).get("name") or name(s), last=t, talk=i["talk"] or mine[h] > 0, code=code or i["code"])
            w = WARN.search(s)
            if w:
                i["warn"] = re.sub(r"\s+", " ", w.group()).strip()[:80]
            if notes.get(n, {}).get("note"):
                i["warn"] = notes[n]["note"]
    out = []
    for n, i in seen.items():
        ok = [x["ts"] for x in load(HOME / "log.json", []) if x["number"] == n and x["result"] in DONE]
        if ok and i["last"] < max(ok) + 2 * 86400:  # 반영에 하루이틀 걸린다. 그 뒤에도 오면 다시 올린다
            continue
        i["again"] = bool(ok)
        out.append(i)
    return sorted(out, key=lambda i: (i["talk"], -i["last"]))


def show(items):
    for k, i in enumerate(items, 1):
        tag = [f"{i['count']}번", datetime.date.fromtimestamp(i["last"]).strftime("%m/%d")]
        tag += ["거부했는데 또 옴"] * i["again"] + ["★ 이 번호와 문자를 주고받은 적 있음"] * i["talk"]
        print(f"{k:>3}. {i['name']}  {i['number']}  ({', '.join(tag)})" + (f"\n     주의: {i['warn']}" if i["warn"] else ""))


def app(args, wait):
    """앱을 따로 띄워야 권한이 터미널이 아니라 앱에 붙는다."""
    with tempfile.TemporaryDirectory() as d:
        out = Path(d) / "out"
        out.touch()
        try:
            subprocess.run(["open", "-n", "-W", "--stdout", out, "--stderr", Path(d) / "err", APP, "--args", *args], timeout=wait)
        except subprocess.TimeoutExpired:
            subprocess.run(["pkill", "-f", "AdSmsOptout.app/Contents/MacOS/optout"])
        ev = [json.loads(l) for l in out.read_text().splitlines() if l.startswith("{")]
    return ev


def setup():
    if not APP.exists() or max(p.stat().st_mtime for p in (HERE / "app").iterdir()) > APP.stat().st_mtime:
        print("앱을 만드는 중이에요")
        APP.parent.mkdir(exist_ok=True)
        if subprocess.run([HERE / "build.sh"]).returncode:
            sys.exit(1)
        # 다시 만든 앱에는 예전 권한이 안 먹는데 설정에는 그대로 보인다. 이 앱의 옛 항목만 지우고 새로 묻는다
        subprocess.run(["tccutil", "reset", "Accessibility", "io.github.bam-bam-2.ad-sms-optout"], capture_output=True)
    print("창이 뜨면 '허용'을 눌러 주세요. 손쉬운 사용은 시스템 설정에서 AdSmsOptout을 켜면 돼요")
    ev = app(["setup"], 120)
    r = ev[-1] if ev else {}
    for k in ("전화 앱", "한국어 받아쓰기", "손쉬운 사용"):
        print(("됨  " if r.get(k) else "안 됨  ") + k)
    print("시스템 오디오 녹음 권한은 첫 통화에서 소리가 들리는지로 확인해요")


def call(picks, go, days):
    items = scan(days)
    chosen = [i for i in items if not i["talk"]] if picks == ["all"] else []
    for p in picks if picks != ["all"] else []:
        hit = [i for i in items if i["number"] == digits(p)] or (items[int(p) - 1:int(p)] if p.isdigit() and 0 < int(p) <= len(items) else [])
        if not hit:
            sys.exit(f"목록에 없어요: {p}")
        chosen += hit
    if not go:
        show(chosen)
        print(f"\n{len(chosen)}곳에 내 휴대폰 번호로 전화해요. 맞으면 --go를 붙여 주세요")
        return
    if not APP.exists():
        sys.exit("먼저 setup을 실행해 주세요")
    for i in chosen:
        print(f"{i['name']} 전화하는 중", flush=True)
        a = ["call", "--number", i["number"], "--me-file", str(HOME / "me")] + (["--code", i["code"]] if i["code"] else [])
        ev = app(a, 170)
        r = next((e for e in reversed(ev) if e["event"] == "result"), None)
        if not r:
            print("  멈췄어요:", next((e["message"] for e in ev if e["event"] == "error"), "앱이 응답하지 않아요"))
            break  # 권한 문제일 수 있으니 다음 곳으로 넘어가지 않는다
        log = load(HOME / "log.json", [])
        log.append({"ts": time.time(), "number": i["number"], "name": i["name"], **{k: r[k] for k in ("result", "note", "steps")}})
        save(HOME / "log.json", log)
        print(f"  {r['result']}: {r['note']}", flush=True)
        time.sleep(3)


def main():
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    p.add_argument("cmd", choices=["setup", "me", "list", "call", "log"])
    p.add_argument("args", nargs="*")
    p.add_argument("--days", type=int, default=183)
    p.add_argument("--go", action="store_true")
    a = p.parse_args()
    if a.cmd == "setup":
        setup()
    elif a.cmd == "me":
        n = digits(a.args[0]) if a.args else ""
        if not re.fullmatch(r"01\d{8,9}", n):
            sys.exit("휴대폰 번호를 숫자로 넣어 주세요")
        HOME.mkdir(mode=0o700, exist_ok=True)
        with open(os.open(HOME / "me", os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600), "w") as f:
            f.write(n)
        print("저장했어요. 끝자리", n[-4:])
    elif a.cmd == "list":
        items = scan(a.days)
        show(items)
        print(f"\n{len(items)}곳이에요" if items else "거부할 곳이 없어요")
    elif a.cmd == "call":
        if not a.args:
            sys.exit("몇 번을 거부할지 골라 주세요. 전부면 all")
        call(a.args, a.go, a.days)
    else:
        for x in load(HOME / "log.json", []):
            print(datetime.datetime.fromtimestamp(x["ts"]).strftime("%m/%d %H:%M"), x["name"], x["result"], "|", x["note"])


if __name__ == "__main__":
    main()

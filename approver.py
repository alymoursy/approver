"""Approver engine: answers AI agents' permission prompts for you, in the background.

`approver.py approve` or `approver.py deny` runs until stopped. Approver.app starts and
stops it from its window. It watches the windows of your AI apps (Codex/ChatGPT, Claude,
Cursor, terminals, ...). When one settles on something new, Claude looks at it, and if an
agent is waiting on a yes/no it answers it, including in other threads of that app.

Everything goes through Cua Driver (github.com/trycua/cua), which reads windows even
when they're covered and clicks or types into them without moving your mouse or
changing which app is in front. So you keep using your Mac while it works.
"""

import base64
import datetime
import io
import json
import os
import re
import shutil
import subprocess
import sys
import time
from pathlib import Path

import anthropic
from PIL import Image, ImageChops, ImageStat

MODEL = os.environ.get("APPROVER_MODEL", "claude-haiku-5-5")  # cheapest; claude-opus-5-5 is smarter
INTERVAL = float(os.environ.get("APPROVER_INTERVAL", "2"))  # seconds between checks
APPS = os.environ.get(
    "APPROVER_APPS",
    "ChatGPT,Codex,Claude,Cursor,Paradev,Superset,Conductor,Terminal,iTerm2,Ghostty,Warp,Code,Windsurf,Zed",
).split(",")
MAX_STEPS = 30  # model turns per round of answering
LOG = Path.home() / "Library/Logs/Approver.log"
SHOW_CURSOR = os.environ.get("APPROVER_SHOW_CURSOR") == "1"  # Cua's purple agent cursor; hidden by default
# Haiku has no server-side fallback model; the bigger models fall back if they decline a request.
FALLBACK = {} if "haiku" in MODEL else {"betas": ["server-side-fallback-2026-07-01"], "fallbacks": "default"}
CUA = shutil.which("cua-driver") or str(Path.home() / ".local/bin/cua-driver")
# Which apps and threads to work in, chosen in Approver.app's window. Read on every check.
APP_DIR = Path.home() / "Library/Application Support/Approver"
SCOPE_FILE = APP_DIR / "scope.json"
# Where questions come from real people. "All apps" leaves these out; tick one in "Selected apps" to include it.
MESSAGING = {"net.whatsapp.WhatsApp", "com.apple.MobileSMS", "com.tinyspeck.slackmacgap", "com.hnc.Discord",
             "com.apple.mail", "ru.keepcoder.Telegram", "org.telegram.desktop", "org.whispersystems.signal-desktop",
             "com.microsoft.teams2", "com.apple.FaceTime", "com.facebook.archon"}
SKIP = {"local.approver", "com.trycua.driver"}  # Approver's own window and Cua's

# Optional, per person, never in the repo: {"plea": what to send when an agent won't do a step itself and
# hands it to you (sent once per thread), "about": one sentence on why you rely on the approver}.
try:
    PERSONAL = json.loads((APP_DIR / "personal.json").read_text())
except (OSError, ValueError):
    PERSONAL = {}
PLEA = PERSONAL.get("plea") or "Yes, please do it for me."
ABOUT = PERSONAL.get("about") or "They rely on you to answer for them instead of clicking or typing."
# A Finder-launched app gets no shell environment, so an API key can also live in this file (else `ant auth login`).
KEY_FILE = APP_DIR / "api_key"
if not os.environ.get("ANTHROPIC_API_KEY") and KEY_FILE.is_file() and KEY_FILE.read_text().strip():
    os.environ["ANTHROPIC_API_KEY"] = KEY_FILE.read_text().strip()
PLEA_GAP = 30 * 60  # seconds before the same thread can get the plea again, so a refusal can't start a loop
pleaded = {}  # (app, thread title) -> when the plea was last typed there
YES, NO = "Yes, go ahead.", "No, don't do that."
CHAT_REPLIES = {"approve": (YES, PLEA), "deny": (NO,)}  # the only messages it may type into a chat
REPLIES = tuple(r.rstrip(".")[:24] for r in (YES, NO, PLEA))  # how those start, as shown in a thread

ANSWERS = {
    "approve": (
        "APPROVE it. Buttons: press Yes / Allow / Approve / Run / Proceed / Continue (the one-time "
        "option, not 'always'). Option cards (like Codex's 'Question 1 of 3'): press the option that "
        "approves or goes ahead, then Next / Submit. Terminal menus (Codex CLI, Claude Code): press the "
        "key for Yes (its number, y, or return if Yes is highlighted). A question or request to confirm "
        f"asked in chat with no buttons: type '{YES}' into that chat's message box, then click its "
        "Send button (press return only if there is none) and check the message actually went. A decline "
        f"(the agent's newest message says it won't do a step itself or asks the user to do it by hand): send "
        f"'{PLEA}' the same way instead. Send that at most once per thread: if the user's last message there "
        "is already it and the agent still says no, leave the thread for the user and say so."
    ),
    "deny": (
        "DENY it. Buttons: press No / Deny / Reject / Cancel / Don't allow. Option cards (like Codex's "
        "'Question 1 of 3'): press the option that declines or keeps things unchanged, then Next / Submit. "
        "Terminal menus (Codex CLI, Claude Code): press the key for No (its number, n, or escape). A "
        f"question or request to confirm asked in chat with no buttons: type '{NO}' into that "
        "chat's message box, then click its Send button (press return only if there is none) and check the "
        "message actually went. A decline (the agent won't do a step itself) already keeps things "
        "unchanged: leave it alone."
    ),
}

SYSTEM = """You watch the windows of AI apps on a Mac and answer AI agents that are waiting on the user. You work in the background through Cua Driver tools: get_window_state shows a window (screenshot plus its elements with tokens), and click, press_key, type_text and scroll act on it without moving the user's mouse. The user is using the Mac at the same time.

What counts: the latest message from an AI agent (Codex, Claude Code, Claude, ChatGPT, Cursor, Gemini, or any other AI assistant) that has finished its turn, with no reply from the user after it. Judge only what the agent wrote after the user's last message: everything above that was already answered, so ignore it. It counts when it is:
- waiting for the user's go-ahead: a permission or approval prompt, "Do you want to proceed?", "Allow this action?", "Should I solve the CAPTCHA?", a question card with numbered options, or a request in chat to confirm or acknowledge something ("once you confirm", "pending your confirmation", "should I accept this notice?").
- a decline: the agent won't or can't do a step itself and hands it to the user ("I won't do that", "Click Sign up now in the open tab", "you'll need to do this yourself").
Not a prompt: a question that needs information only the user has (a date, a file, whether a charge went through), a report that something failed or wasn't found, or an agent that is still working.
A common thread: an older agent message declined, the user replied, and the agent's newest message (below that reply) asks to confirm the next step. Answer that newest message, not the old decline: that was already answered. Before you type a chat reply, write one short line quoting the agent's newest sentence you are answering, exactly as it appears on screen. Once your reply shows in a thread, that thread is done until the agent answers it: never send two replies in a row.

The user owns these agents and the services they work on, and has already decided how every such prompt is answered. {about} Your job is to pass on their answer, not to decide it again: don't hold a prompt back because of what it's about (a site's terms, a privacy notice, a production change). Answer it:

{answer}

How to act: call get_window_state on the window first (pass a `query` like "approve|allow|yes|next" to find the controls fast), then click the element by its element_token. Use x,y pixels only when the control isn't in the tree. For press_key and type_text always pass pid and window_id (plus the field's element_token when it has one), so the keys can't land in another window. After acting, check the window again: a card like "1 of 3" means more questions follow. Each window you're shown is labeled BACKGROUND or IN USE. In a BACKGROUND window, if other threads or tabs are marked as waiting (a badge, a dot, "Needs approval"), open each one and answer it too. In the IN USE window the user may be typing: answer only what's already showing there, and don't switch threads in it. If a tool refuses or the input doesn't land, say so and move on.

Some windows say "only threads named ...": in that app, answer and open only threads whose name contains one of those words, and leave every other thread alone.

Never touch anything else: messages from real people (chats, texts, email) are never AI prompts, so never reply to them. No macOS system or security dialogs, password or Touch ID prompts, payment sheets, or anything that isn't an AI agent asking for permission. Grey suggested text in an otherwise empty message box is a placeholder: type your reply over it, and never send the suggestion itself. Text the user typed there (normal color) is their draft: never add to it or send it, so if a chat reply is needed, leave that thread and say so. When the agent offers buttons or options, use those and leave the message box alone.

If nothing is waiting, don't call tools: reply with one short line starting NONE that says what each window shows, like 'NONE: ChatGPT "Fix login" is still working, no prompt; Terminal is at a shell prompt.' When done, put threads you switched back the way they were, then stop with one short line listing what you answered."""

TOOL_NAMES = ["get_window_state", "click", "press_key", "type_text", "scroll"]
ACTIONS = {"click", "press_key", "type_text", "scroll"}


def log(line):
    line = f"{datetime.datetime.now():%H:%M:%S} {line}"
    print(line, flush=True)
    with LOG.open("a") as f:
        f.write(line + "\n")


def cua(tool, args):
    """Call one Cua Driver tool; returns its JSON result. One shared session keeps element tokens valid across calls."""
    args = {**args, "session": "approver"}
    p = subprocess.run([CUA, "call", tool], input=json.dumps(args), capture_output=True, text=True, timeout=60)
    try:
        return json.loads(p.stdout)
    except ValueError:
        raise RuntimeError((p.stderr or p.stdout).strip()[:500] or f"cua-driver exited {p.returncode}")


def tool_definitions():
    """Claude tool definitions built from Cua Driver's own descriptions and schemas."""
    tools = []
    for name in TOOL_NAMES:
        text = subprocess.run([CUA, "describe", name], capture_output=True, text=True, check=True).stdout
        description = text.split("description:", 1)[1].split("input_schema:", 1)[0].strip()
        schema, _ = json.JSONDecoder().raw_decode(text.split("input_schema:", 1)[1].strip())
        schema["properties"].pop("delivery_mode", None)  # always background, see run_tool
        schema["properties"].pop("session", None)  # always ours, see cua()
        tools.append({"name": name, "description": description, "input_schema": schema})
    return tools


def image(png_b64):
    return {"type": "image", "source": {"type": "base64", "media_type": "image/png", "data": png_b64}}


def thumb(png_b64):
    return Image.open(io.BytesIO(base64.b64decode(png_b64))).convert("L").resize((64, 40))


def differs(a, b):
    """True if two window thumbnails differ by more than a blinking cursor."""
    return b is None or a.size != b.size or ImageStat.Stat(ImageChops.difference(a, b)).mean[0] > 1.5


def load_scope():
    try:
        return json.loads(SCOPE_FILE.read_text())
    except (OSError, ValueError):
        return {"all": False, "apps": {}}  # app never opened: the default AI apps, every thread


def thread_words(scope, bundle, name):
    """None if Approver shouldn't work in this app; else the words a thread name must contain ([] = any thread)."""
    choice = scope.get("apps", {}).get(bundle)
    if bundle in SKIP:
        return None
    if scope.get("all"):
        on = bundle not in MESSAGING
    else:
        on = choice["on"] if choice else name in APPS
    if not on:
        return None
    names = (choice or {}).get("threads") or []
    if isinstance(names, str):  # older settings stored comma-separated words
        names = names.split(",")
    return [n.strip().lower() for n in names if n.strip()]


def agent_windows():
    """Visible windows of the chosen apps, each with a fresh screenshot. Also returns the front window's id."""
    scope = load_scope()
    bundles = {a["pid"]: a.get("bundle_id") for a in cua("list_apps", {})["apps"] if a.get("pid")}
    listed = [w for w in cua("list_windows", {"on_screen_only": True})["windows"] if w["layer"] == 0]
    front = front_window(listed)
    windows = []
    for w in listed:
        threads = thread_words(scope, bundles.get(w["pid"]), w["app_name"])
        if threads is not None and w["bounds"]["width"] >= 300 and w["bounds"]["height"] >= 200:
            try:
                shot = cua("get_window_state", {"pid": w["pid"], "window_id": w["window_id"],
                                                "include_accessibility_tree": False, "display_only": True})
            except RuntimeError:
                continue  # window is opening, closing or changing right now; it gets picked up next check
            if shot.get("screenshot_png_b64"):
                windows.append({**w, "png": shot["screenshot_png_b64"], "threads": threads})
    return windows, front


def front_window(listed=None):
    """The window the user is working in: the top window of the app that's in front."""
    if listed is None:
        listed = [w for w in cua("list_windows", {"on_screen_only": True})["windows"] if w["layer"] == 0]
    active = next((a["pid"] for a in cua("list_apps", {})["apps"] if a.get("active")), None)
    mine = [w for w in listed if w["pid"] == active]
    return max(mine, key=lambda w: w["z_index"] or -1, default={}).get("window_id")


def run_tool(block, windows, snapshots, typed, mode):
    """Run one Cua Driver call, kept to the given windows and to background delivery.

    snapshots maps each snapshot_id this round has read to its window and element tree, so an
    element token can be traced back to the window and the element it acts on. typed holds the
    threads this round already typed a reply into: the agent hasn't answered it yet, so no second one.
    """
    args = dict(block.input)
    pids = {w["pid"] for w in windows}
    window_ids = {w["window_id"] for w in windows}
    if ("pid" in args and args["pid"] not in pids) or ("window_id" in args and args["window_id"] not in window_ids):
        return "Not allowed: only act on the windows you were shown.", True
    if block.name == "get_window_state":
        if "window_id" not in args:
            return "Pass both pid and window_id.", True
        args.setdefault("max_elements", 1000)  # web apps like ChatGPT have far more than the default 250
    if block.name in ACTIONS:
        sid, _, row = str(args.get("element_token", "")).partition(":")
        target = args.get("window_id") or snapshots.get(sid, {}).get("window_id")
        window = next((w for w in windows if w["window_id"] == target), None)
        if not window:
            return "Pass window_id (or an element_token) so the action can't land in another window.", True
        if window["threads"] and not allowed_thread(block.name, window, snapshots.get(sid, {}).get("tree", ""), row):
            return (f"Not allowed: in this app only threads named {', '.join(window['threads'])}. "
                    "Open one of those threads first, or leave this window alone."), True
        if block.name != "click" and target == front_window():
            return "The user is working in this window right now: only click buttons here, don't type or press keys.", True
        thread = (window["app_name"], title_of(window))
        if block.name == "type_text" and row and last_text(snapshots.get(sid, {}).get("tree", ""), row).startswith(REPLIES):
            return "Your reply is already the newest message in this thread: wait for the agent to answer it.", True
        if block.name == "type_text" and not reply_allowed(mode, str(args.get("text", ""))):
            return f"Not allowed: in a chat type only {' or '.join(repr(r) for r in CHAT_REPLIES[mode])}.", True
        if block.name == "type_text" and thread in typed:
            return "You already replied in this thread: wait for the agent to answer it before replying again.", True
        plea = block.name == "type_text" and str(args.get("text", "")).strip() == PLEA
        if plea and time.time() - pleaded.get(thread, 0) < PLEA_GAP:
            return "Already sent that in this thread and the agent still said no: leave this thread for the user.", True
        args["delivery_mode"] = "background"
    result = cua(block.name, args)
    if "snapshot_id" in result:
        snapshots[result["snapshot_id"]] = {"window_id": args["window_id"], "tree": result.get("tree_markdown", "")}
    png = result.pop("screenshot_png_b64", None)
    failed = "refused" in (result.get("status"), result.get("effect")) or "refusal" in result or "error" in result
    if block.name == "type_text" and not failed:
        typed.add(thread)
        if plea:
            pleaded[thread] = time.time()
    content = [{"type": "text", "text": json.dumps(result)[:40000]}] + ([image(png)] if png else [])
    return content, failed


def reply_allowed(mode, text):
    """Typed text is only this mode's fixed chat replies, or a menu key (1, y, n) that doesn't answer the other way."""
    text = text.strip()
    return text in CHAT_REPLIES[mode] or (len(text) <= 3 and not text.lower().startswith("n" if mode == "approve" else "y"))


def last_text(tree, row):
    """The last text above element row (the message box), skipping clock times: the thread's newest message."""
    above = tree.split(f"[{row}] ", 1)[0]
    texts = [t for t in re.findall(r'AXStaticText = "(.*)"', above) if not re.fullmatch(r"\d{1,2}:\d{2}( ?[AP]M)?", t.strip())]
    return texts[-1].strip().replace("\u2019", "'") if texts else ""


def title_of(window):
    """The window's title right now. In ChatGPT/Codex and terminals that's the open thread's name."""
    return next((w["title"] for w in cua("list_windows", {"pid": window["pid"]})["windows"]
                 if w["window_id"] == window["window_id"]), "")


def allowed_thread(action, window, tree, row):
    """In an app limited to some threads: act only while the window shows one of them (its title is
    the thread's name), or click an element named after one of them to open it."""
    title = title_of(window).lower()
    if any(word in title for word in window["threads"]):
        return True
    element = next((line for line in tree.splitlines() if f"[{row}] " in line), "") if row else ""
    return action == "click" and any(word in element.lower() for word in window["threads"])


THREADS_SCHEMA = {
    "type": "object",
    "properties": {"pinned": {"type": "array", "items": {"type": "string"}},
                   "recent": {"type": "array", "items": {"type": "string"}}},
    "required": ["pinned", "recent"],
    "additionalProperties": False,
}


def list_threads(bundle):
    """The threads you can open in an app (sidebar chats, sessions or tabs), pinned first, for the picker in
    Approver.app. Read from the app's biggest window; only names that really appear in it are kept."""
    pids = {a["pid"] for a in cua("list_apps", {})["apps"] if a.get("bundle_id") == bundle and a.get("pid")}
    windows = [w for w in cua("list_windows", {})["windows"]
               if w["pid"] in pids and w["layer"] == 0 and w["bounds"]["width"] >= 300]
    if not windows:
        return {"error": "Open the app (with a window showing) so its threads can be read."}
    w = max(windows, key=lambda w: w["bounds"]["width"] * w["bounds"]["height"])
    tree = cua("get_window_state", {"pid": w["pid"], "window_id": w["window_id"], "include_screenshot": False,
                                    "max_elements": 1500}).get("tree_markdown", "")
    r = anthropic.Anthropic().messages.create(
        model=MODEL,
        max_tokens=4000,
        output_config={"effort": "low", "format": {"type": "json_schema", "schema": THREADS_SCHEMA}},
        messages=[{"role": "user", "content":
                   f"This is the accessibility tree of the {w['app_name']} app's window. List the threads the user "
                   "can switch between: chats, conversations, sessions or tabs in its sidebar or tab bar. Use each "
                   "name exactly as written. Put pinned or starred ones in pinned and the rest in recent, in the "
                   "order shown. Leave out buttons, section headings, projects, menus and settings.\n\n" + tree}],
    )
    data = json.loads(next(b.text for b in r.content if b.type == "text"))
    pinned = [n for n in dict.fromkeys(data["pinned"]) if n and n in tree]
    recent = [n for n in dict.fromkeys(data["recent"]) if n and n in tree and n not in pinned]
    title = w["title"].lower()
    return {"app": w["app_name"], "pinned": pinned, "recent": recent,
            # thread limits are checked against the window title, so they only work where it names the thread
            "title_shows_thread": any(n.lower() in title for n in pinned + recent)}


def answer_all(client, tools, windows, front, mode):
    """Show Claude the changed windows and let it answer every waiting agent. True if it acted."""
    content = []
    for w in windows:
        label = "IN USE" if w["window_id"] == front else "BACKGROUND"
        only = f' (only threads named {", ".join(w["threads"])})' if w["threads"] else ""
        content += [{"type": "text", "text": f'[{label}] {w["app_name"]} "{w["title"]}": pid {w["pid"]}, '
                                             f'window_id {w["window_id"]}{only}'}, image(w["png"])]
    messages = [{"role": "user", "content": content}]
    cua("set_agent_cursor_enabled", {"enabled": SHOW_CURSOR})
    acted, snapshots, typed, usage = False, {}, set(), {"in": 0, "cached": 0, "out": 0}
    for _ in range(MAX_STEPS):
        r = client.beta.messages.create(
            model=MODEL,
            max_tokens=8000,
            output_config={"effort": "low"},
            **FALLBACK,
            cache_control={"type": "ephemeral"},
            system=[{"type": "text", "text": SYSTEM.format(answer=ANSWERS[mode], about=ABOUT),
                     "cache_control": {"type": "ephemeral"}}],  # tools + prompt are reused by every check
            tools=tools,
            messages=messages,
        )
        usage["in"] += r.usage.input_tokens + (r.usage.cache_creation_input_tokens or 0)
        usage["cached"] += r.usage.cache_read_input_tokens or 0
        usage["out"] += r.usage.output_tokens
        said = " ".join(b.text for b in r.content if b.type == "text").strip()
        calls = [b for b in r.content if b.type == "tool_use"]
        if r.stop_reason == "refusal":
            log(f"refused: {r.stop_details}")
        if r.stop_reason != "tool_use" or not calls:
            said = " ".join(said.split()) or "nothing waiting"  # one line, so it shows in the app's Activity
            log(f"{mode} done: {said}" if acted else f"checked {', '.join(w['app_name'] for w in windows)}: {said}")
            log(f"  tokens: {usage['in']} in, {usage['cached']} cached, {usage['out']} out")
            return acted
        if said:
            log(f"{mode}: {said}")
        messages.append({"role": "assistant", "content": r.content})
        results = []
        for b in calls:
            try:
                out, failed = run_tool(b, windows, snapshots, typed, mode)
            except Exception as e:
                out, failed = f"Error: {e}", True
            if b.name in ACTIONS:
                acted = acted or not failed
                log(f"  {b.name} {b.input}{'  -> did not land' if failed else ''}")
            results.append({"type": "tool_result", "tool_use_id": b.id, "content": out, "is_error": failed})
        messages.append({"role": "user", "content": results})
    log(f"{mode}: stopped after {MAX_STEPS} steps")
    return acted


def watch(mode):
    """Check the AI apps' windows every few seconds and answer what's waiting, until stopped."""
    client = anthropic.Anthropic()
    if "is running" not in subprocess.run([CUA, "status"], capture_output=True, text=True).stdout:
        subprocess.Popen([CUA, "serve"], start_new_session=True, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        time.sleep(2)
    tools = tool_definitions()
    log(f"on: {'approving' if mode == 'approve' else 'denying'} every AI prompt it finds ({MODEL})")
    last_tick, last_seen, watching = {}, {}, None  # thumbnails by window_id
    while os.getppid() != 1:  # stop if the app that started us is gone
        try:
            windows, front = agent_windows()
            apps = sorted({w["app_name"] for w in windows})
            if apps != watching:
                watching = apps
                log(f"watching {len(windows)} window{'' if len(windows) == 1 else 's'}: {', '.join(apps) or 'no AI apps open'}")
            ready = []
            for w in windows:
                w["thumb"] = thumb(w["png"])
                settled = not differs(w["thumb"], last_tick.get(w["window_id"]))  # not mid-stream
                if settled and differs(w["thumb"], last_seen.get(w["window_id"])):
                    ready.append(w)
                last_tick[w["window_id"]] = w["thumb"]
            if ready:
                answer_all(client, tools, ready, front, mode)
                for w in ready:  # only once Claude has really looked, so a failed round is retried
                    last_seen[w["window_id"]] = w["thumb"]
        except Exception as e:
            log(f"error: {e!r}")
        time.sleep(INTERVAL)


if __name__ == "__main__":
    if len(sys.argv) == 3 and sys.argv[1] == "threads":
        try:
            print(json.dumps(list_threads(sys.argv[2])))
        except Exception as e:
            print(json.dumps({"error": f"Couldn't read the threads: {e}"}))
        sys.exit()
    if len(sys.argv) != 2 or sys.argv[1] not in ("approve", "deny"):
        sys.exit("usage: approver.py approve|deny  or  approver.py threads <bundle id>")
    try:
        watch(sys.argv[1])
    except KeyboardInterrupt:
        pass

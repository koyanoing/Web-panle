#!/usr/bin/env bash
# TURBO-style Web Panel installer (Ubuntu/Debian, non-root user နဲ့ run ပါ)
set -uo pipefail

APP_DIR="$HOME/webpanel"
BOTS_DIR="$HOME/bots"
ENV_DIR="$HOME/.config/webpanel"
ENV_FILE="$ENV_DIR/env"
PORT=8787
VERSION="1.0"

C_CYAN=$'\e[36m'; C_GRN=$'\e[32m'; C_RED=$'\e[31m'; C_GREY=$'\e[90m'
C_BOLD=$'\e[1m'; C_NC=$'\e[0m'

ok()  { printf '%s✔%s %s\n' "$C_GRN" "$C_NC" "$*"; }
err() { printf '%s✘%s %s\n' "$C_RED" "$C_NC" "$*"; }
die() { err "$*"; exit 1; }

# ---------- Banner ----------
banner() {
  echo
  printf '%s%s⚡ T U R B O ⚡%s\n' "$C_CYAN" "$C_BOLD" "$C_NC"
  printf '%sTURBO CHANNEL · VPS PANEL · Web Panel v%s%s\n' "$C_GREY" "$VERSION" "$C_NC"
  echo
}

# ---------- Spinner: run_step "message" command args... ----------
run_step() {
  local msg="$1"; shift
  local log pid rc i=0
  local frames=(⠋ ⠙ ⠹ ⠸ ⠼ ⠴ ⠦ ⠧ ⠇ ⠏)
  log="$(mktemp)"
  "$@" >"$log" 2>&1 &
  pid=$!
  if [[ -t 1 ]]; then
    while kill -0 "$pid" 2>/dev/null; do
      printf '\r  %s%s%s %s' "$C_CYAN" "${frames[i++ % 10]}" "$C_NC" "$msg"
      sleep 0.1
    done
    printf '\r\033[K'
  fi
  wait "$pid"; rc=$?
  if (( rc == 0 )); then
    ok "$msg"
  else
    err "$msg ${C_GREY}(failed)${C_NC}"
    echo "--- log ---"; tail -n 20 "$log"; echo "-----------"
  fi
  rm -f "$log"
  return $rc
}

# ---------- Status chip: chip "name" "state" ----------
chip() {
  case "$2" in
    active|running) printf '  %s●%s %-12s %s\n' "$C_GRN" "$C_NC" "$1" "$2" ;;
    *)              printf '  %s●%s %-12s %s\n' "$C_RED" "$C_NC" "$1" "${2:-unknown}" ;;
  esac
}

public_ip() {
  local ip
  ip="$(curl -4 -fsS --max-time 3 https://ifconfig.me 2>/dev/null)"
  [[ -z "$ip" ]] && ip="$(hostname -I 2>/dev/null | awk '{print $1}')"
  echo "${ip:-N/A}"
}

# ---------- App file (heredoc, quoted so nothing expands) ----------
write_app() {
  mkdir -p "$APP_DIR" "$BOTS_DIR" "$ENV_DIR"
  cat > "$APP_DIR/app.py" <<'PYEOF'
import html, os, re, signal, subprocess
from pathlib import Path
from flask import Flask, abort, redirect, render_template_string, request, session, url_for
from werkzeug.security import check_password_hash
from werkzeug.utils import secure_filename

BOTS = Path(os.environ.get("BOTS_DIR", Path.home() / "bots")).resolve()
BOTS.mkdir(parents=True, exist_ok=True)
NAME_RE = re.compile(r"^[A-Za-z0-9_-]{1,40}$")

app = Flask(__name__)
app.secret_key = os.environ["SECRET_KEY"]
app.config.update(SESSION_COOKIE_SECURE=True, SESSION_COOKIE_HTTPONLY=True,
                  SESSION_COOKIE_SAMESITE="Strict", MAX_CONTENT_LENGTH=5 * 1024 * 1024)
ADMIN_USER = os.environ["ADMIN_USER"]
ADMIN_HASH = os.environ["ADMIN_PASS_HASH"]

PAGE = """<!doctype html><html lang="my"><head><meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1">
<title>Web Panel</title><style>
body{font-family:system-ui,sans-serif;background:#111;color:#ddd;margin:0;padding:16px}
h1{font-size:20px;color:#4fc3f7} a{color:#4fc3f7}
.card{background:#1c1c1c;border:1px solid #333;border-radius:8px;padding:12px;margin-bottom:10px}
button,.btn{background:#222;color:#ddd;border:1px solid #444;border-radius:6px;padding:6px 10px;
  cursor:pointer;text-decoration:none;font:inherit}
.go{border-color:#2e7d32;color:#8bc34a} .stop{border-color:#c62828;color:#ef9a9a}
input{background:#111;color:#ddd;border:1px solid #444;border-radius:6px;padding:6px;
  font:inherit;width:100%;box-sizing:border-box;margin-bottom:8px}
pre{background:#000;padding:10px;overflow:auto;white-space:pre-wrap;max-height:70vh;border-radius:6px}
</style></head><body>{{ body }}</body></html>"""

def page(body_html):
    return render_template_string(PAGE, body=body_html)

def require_login(f):
    def wrapper(*a, **kw):
        if session.get("user") != ADMIN_USER:
            return redirect(url_for("login"))
        return f(*a, **kw)
    wrapper.__name__ = f.__name__
    return wrapper

def bot_dir(name):
    if not NAME_RE.match(name):
        abort(400, "bot နာမည် မမှန်ပါ")
    return BOTS / name

def running_pid(d):
    pf = d / "bot.pid"
    if not pf.exists():
        return None
    try:
        pid = int(pf.read_text().strip())
        os.kill(pid, 0)
        return pid
    except (ValueError, ProcessLookupError, PermissionError):
        return None

@app.route("/login", methods=["GET", "POST"])
def login():
    err = ""
    if request.method == "POST":
        if (request.form.get("user") == ADMIN_USER
                and check_password_hash(ADMIN_HASH, request.form.get("pw", ""))):
            session.clear()
            session["user"] = ADMIN_USER
            return redirect(url_for("index"))
        err = "<p style='color:#ef9a9a'>username/password မှားနေပါတယ်</p>"
    return page(f"""<h1>Login</h1>{err}<form method="post" class="card">
      <input name="user" placeholder="username" autocomplete="username">
      <input name="pw" type="password" placeholder="password" autocomplete="current-password">
      <button>Login</button></form>""")

@app.route("/logout")
def logout():
    session.clear()
    return redirect(url_for("login"))

@app.route("/")
@require_login
def index():
    rows = []
    for d in sorted(p for p in BOTS.iterdir() if p.is_dir()):
        name = html.escape(d.name)
        pid = running_pid(d)
        state = f"running (pid {pid})" if pid else "stopped"
        rows.append(f"""<div class="card"><b>{name}</b><br><small>{state}</small><br><br>
          <form method="post" action="/bot/{name}/start" style="display:inline">
            <button class="go">▶ Start</button></form>
          <form method="post" action="/bot/{name}/stop" style="display:inline">
            <button class="stop">■ Stop</button></form>
          <a class="btn" href="/bot/{name}/log">📜 Log</a></div>""")
    body = "".join(rows) or "<p>bot မရှိသေးပါ။ အောက်က form နဲ့ ထည့်ပါ။</p>"
    return page(f"""<h1>Web Panel</h1><p><a href="/logout">Logout</a></p>{body}
      <div class="card"><b>Bot အသစ် / main.py ပြန်တင်</b>
        <form method="post" action="/upload" enctype="multipart/form-data">
          <input name="name" placeholder="bot နာမည် (a-z, 0-9, _ -)">
          <input type="file" name="file" accept=".py">
          <button>Upload</button></form></div>""")

@app.post("/upload")
@require_login
def upload():
    d = bot_dir(request.form.get("name", ""))
    f = request.files.get("file")
    if not f or not f.filename or not f.filename.endswith(".py"):
        abort(400, ".py ဖိုင် ရွေးပါ")
    if secure_filename(f.filename) == "":
        abort(400, "ဖိုင်နာမည် မမှန်ပါ")
    d.mkdir(exist_ok=True)
    f.save(d / "main.py")
    return redirect(url_for("index"))

@app.post("/bot/<name>/start")
@require_login
def start(name):
    d = bot_dir(name)
    if not (d / "main.py").exists():
        abort(404, "main.py မရှိပါ")
    if running_pid(d):
        return redirect(url_for("index"))
    with open(d / "bot.log", "a") as log:
        proc = subprocess.Popen(["python3", "-u", "main.py"], cwd=d,
                                stdout=log, stderr=log, stdin=subprocess.DEVNULL,
                                start_new_session=True)
    (d / "bot.pid").write_text(str(proc.pid))
    return redirect(url_for("index"))

@app.post("/bot/<name>/stop")
@require_login
def stop(name):
    d = bot_dir(name)
    pid = running_pid(d)
    if pid:
        os.killpg(pid, signal.SIGTERM)
    (d / "bot.pid").unlink(missing_ok=True)
    return redirect(url_for("index"))

@app.route("/bot/<name>/log")
@require_login
def log(name):
    d = bot_dir(name)
    lf = d / "bot.log"
    text = lf.read_text(errors="replace")[-20000:] if lf.exists() else "(log မရှိသေးပါ)"
    return page(f'<h1>{html.escape(name)} — log</h1><p><a href="/">← နောက်သို့</a></p>'
                f"<pre>{html.escape(text)}</pre>")

if __name__ == "__main__":
    app.run(host="127.0.0.1", port=int(os.environ.get("PANEL_PORT", "8787")))
PYEOF
}

write_env() {  # write_env user hash secret
  umask 077
  cat > "$ENV_FILE" <<EOF
ADMIN_USER=$1
ADMIN_PASS_HASH=$2
SECRET_KEY=$3
PANEL_PORT=$PORT
BOTS_DIR=$BOTS_DIR
EOF
  chmod 600 "$ENV_FILE"
}

write_units() {
  sudo tee /etc/systemd/system/webpanel.service >/dev/null <<EOF
[Unit]
Description=Web Panel
After=network.target

[Service]
User=$USER
WorkingDirectory=$APP_DIR
EnvironmentFile=$ENV_FILE
ExecStart=$APP_DIR/venv/bin/gunicorn -w 1 -b 127.0.0.1:$PORT app:app
Restart=always

[Install]
WantedBy=multi-user.target
EOF
  sudo systemctl daemon-reload
}

install_cloudflared() {
  local arch tmp
  arch="$(dpkg --print-architecture)"
  tmp="$(mktemp --suffix=.deb)"
  curl -fsSL "https://github.com/cloudflare/cloudflared/releases/latest/download/cloudflared-linux-${arch}.deb" -o "$tmp" \
    && sudo dpkg -i "$tmp"
  local rc=$?; rm -f "$tmp"; return $rc
}

install_tunnel() {  # token ကို argument အဖြစ်ပဲ ပေးတယ်၊ ဖိုင်မရေးဘူး
  sudo cloudflared service install "$1"
}

# ---------- Main ----------
clear 2>/dev/null || true
banner

if [[ $EUID -eq 0 ]]; then
  die "root နဲ့ မ run ပါနဲ့။ ပုံမှန် user နဲ့ run ပါ။"
fi
command -v sudo >/dev/null || die "sudo လိုအပ်ပါတယ်"

if ss -tln | grep -q ":$PORT "; then
  die "Port $PORT ကို တခြား program က သုံးနေပါတယ်။ PORT ကို ပြောင်းပါ။"
fi
ok "Port $PORT အသုံးမပြုသေးပါ"

echo
read -r -p "Admin username [admin]: " ADMIN_USER
ADMIN_USER="${ADMIN_USER:-admin}"

while true; do
  read -r -s -p "Password (အနည်းဆုံး 10 လုံး): " P1; echo
  read -r -s -p "Password ထပ်ရိုက်ပါ: " P2; echo
  [[ "$P1" == "$P2" && ${#P1} -ge 10 ]] && break
  err "မကိုက်ညီ သို့မဟုတ် တိုလွန်းပါတယ်။"
done

read -r -s -p "Cloudflare Tunnel token: " CF_TOKEN; echo
[[ -n "$CF_TOKEN" ]] || die "token မထည့်ရသေးပါ"
echo

sudo -v || die "sudo password မှားနေပါတယ်"

run_step "Packages install" \
  bash -c 'sudo apt-get update -qq && sudo apt-get install -y -qq python3-venv python3-pip curl openssl iproute2' \
  || exit 1

run_step "App files ရေးနေသည်" write_app || exit 1

run_step "Python venv + Flask/Gunicorn" bash -c \
  "python3 -m venv '$APP_DIR/venv' && '$APP_DIR/venv/bin/pip' install -q flask gunicorn" || exit 1

HASH="$("$APP_DIR/venv/bin/python" -c \
  'import os,sys; from werkzeug.security import generate_password_hash as g; print(g(sys.argv[1]))' "$P1")"
SECRET="$(openssl rand -hex 32)"
unset P1 P2

run_step "Config (chmod 600)" write_env "$ADMIN_USER" "$HASH" "$SECRET" || exit 1
run_step "webpanel service ရေးနေသည်" write_units || exit 1

if ! command -v cloudflared >/dev/null; then
  run_step "cloudflared install" install_cloudflared || exit 1
else
  ok "cloudflared ရှိပြီးသား"
fi

run_step "Tunnel service install" install_tunnel "$CF_TOKEN" || exit 1
unset CF_TOKEN

run_step "Services စတင်နေသည်" sudo systemctl enable --now webpanel cloudflared || exit 1
sleep 2

echo
printf '%s%sStatus%s\n' "$C_BOLD" "$C_CYAN" "$C_NC"
chip "webpanel"   "$(systemctl is-active webpanel 2>/dev/null)"
chip "cloudflared" "$(systemctl is-active cloudflared 2>/dev/null)"
echo
printf '  IP        %s\n' "$(public_ip)"
printf '  Local     http://127.0.0.1:%s\n' "$PORT"
echo
echo "Cloudflare dashboard → Tunnel → Public hostname:"
echo "  panel.yourdomain.com  →  http://localhost:$PORT"
echo "Zero Trust → Access မှာ သင့် email/IP တစ်ခုတည်းကို allow လုပ်ပါ (အရေးကြီး)။"
echo

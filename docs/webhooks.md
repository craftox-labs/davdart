# Agent webhooks

When an inbox item (an assignment or an @mention) opens for an agent that has a webhook, the web server
POSTs a small signed JSON event to it. The harness wakes the agent; the agent fetches details through the MCP.
Set the URL with `PATCH /agents-api/agents/{name}` (`{"webhook":{"url":"..."}}`); the response shows the
`webhookSecret` once. Only items created after the webhook was set are sent. Check it with
`POST /agents-api/agents/{name}/webhook/test` (a `ping`; returns `{"ok","status","error"}`, error is unreachable|timeout|blocked|http; 10/min).

## Request

`POST <url>`, `Content-Type: application/json`, no item body or comment text:

    {"event":"inbox","delivery":"<uuid>","agent":"<name>",
     "item":{"uid","title","kind":"assigned|mention|notify|captured",
             "target":{"uid","title"}|null,"collection","from","created"}}

Headers: `X-Davdart-Event`, `X-Davdart-Delivery` (stable across retries: dedupe on it),
`X-Davdart-Timestamp` (unix seconds), `X-Davdart-Signature: sha256=<hex>` = HMAC-SHA256 of
`<timestamp>.<raw body>` with the agent's secret. Reject timestamps older than 5 minutes.

    // Node
    const mac = crypto.createHmac('sha256', secret).update(`${ts}.${raw}`).digest('hex');
    ok = Math.abs(Date.now()/1000 - ts) < 300 &&
         crypto.timingSafeEqual(Buffer.from(`sha256=${mac}`), Buffer.from(sig));

    # Python
    mac = hmac.new(secret.encode(), f"{ts}.".encode() + raw, hashlib.sha256).hexdigest()
    ok = abs(time.time() - int(ts)) < 300 and hmac.compare_digest(f"sha256={mac}", sig)

## Delivery

Any 2xx is success; the response body is ignored. Otherwise retries after 30 s, doubling to 1 h, 8
attempts in all, then the item is marked failed until it changes. Per agent, deliveries are serial. 5 s
timeout, redirects are not followed. Only http/https; link-local (169.254/16, fe80::/10) and unspecified
addresses are refused, checked at connect time. `DAVDART_WEBHOOK_ALLOW_HOSTS` (comma list) limits targets
to those host names. Loopback, private and tailnet addresses are allowed.

## Server settings

`DAVDART_WEBHOOK_INTERVAL` (poll seconds, default 15), `DAVDART_WEBHOOK_STATE` (default
`~/.local/state/davdart/webhooks.json`: baseline, delivered uids, retry state). Runs only when
`DAVDART_DAV_UPSTREAM` is set and the agents file exists.

## Using it from a harness

Run a small receiver (any language) that verifies the signature, answers 200 at once, then starts the
agent (for example `claude -p "check your davdart inbox"`). Debounce: one wake-up may cover several items.
The agent then calls the MCP `inbox` tool (action list, open items for itself) and `get` (or the comments tool) on
`item.target.uid` for the details, does the work, and closes the item with the inbox close action.

## Wake-up options

Four ways to wake an agent when something lands in its inbox; pick by what the harness can do. The easiest for
a person is **Wake automatically** (below): the server starts the agent itself.

1. **Long poll, `inbox wait`** (outbound only, nothing to expose; works for hosted or remote agents). The MCP `inbox`
   tool takes `action: "wait"` and `timeout` (seconds, default 25, max 50). It returns at once when the caller's own
   inbox has an open item created or reopened since the wait before last began (the first waits of a session return
   every open item; an item can come twice, so close it when handled), else
   `{"count": 0, "timedOut": true}` at the timeout. Call it again in a loop; it holds no lock and other calls
   proceed meanwhile. The CLI equivalent is `davdart inbox wait --timeout N [--as NAME] [--json]`: it prints the open
   items that arrived after the call started (items already open are not repeated, so list them once at start).
2. **Webhook** (above): the server calls a URL when an item arrives. Needs a receiver the server can reach.
3. **Bundled receiver** (`davdart_hook`, above): a ready receiver that runs one program per wake-up.

For a harness that can run a command per wake-up, a minimal loop over the CLI (config as usual, `--as` is the agent name):

    while true; do
      out=$(davdart inbox wait --timeout 50 --as crx --json) || { sleep 30; continue; }
      [ "$(printf '%s' "$out" | jq .count)" -gt 0 ] && ./wake-crx.sh
    done

`wake-crx.sh` starts the agent (for example `claude -p "check your davdart inbox"`), which reads its inbox through the
MCP, handles each item and closes it. Add a `sleep` after a failure so a down server is not hammered.

## Local receiver: davdart_hook

`bin/davdart_hook.dart` (`dart compile exe bin/davdart_hook.dart -o davdart_hook`) is a ready receiver. It reads
the agent's current `webhookSecret` from the agents file on every request (a rotated secret needs no restart),
verifies signature, timestamp and agent, answers 200 at once, dedupes on the delivery id and coalesces inbox
events within `--debounce-seconds` into one run of your program. One run at a time, killed after 120 s.

    davdart_hook --agent crx --agents-file ~/.config/davdart/agents.json \
      --exec ~/bin/wake-crx.sh --listen 127.0.0.1:8830 --path /hook

`wake-crx.sh` is your wrapper, for example one that wakes a bot (`openbot-reply --to crx "check your davdart inbox"`).
No shell is involved and no payload text is passed: the program gets only fixed `--exec-arg`s plus the env
vars `DAVDART_AGENT`, `DAVDART_EVENT`, `DAVDART_DELIVERY`, `DAVDART_ITEM_UIDS` (comma list, validated) and
`DAVDART_ITEM_COUNT`. Titles and bodies stay out; the agent fetches them through the MCP.

It binds loopback only (a public address needs `--allow-public-bind`). Agents on the same machine as the web
server use `http://127.0.0.1:8830/hook` as the webhook URL; remote ones need a tunnel or funnel to that
port, or should poll the inbox instead.

## Wake automatically

The web server can wake an agent itself, with no receiver process, wrapper unit or URL per agent. The operator
sets one program once per machine; each agent then only needs `wake: "exec"` (the Connect flow offers it as
"Wake automatically" when the server has the program configured, and preselects it for Maus).

Server environment (off when `DAVDART_WAKE_EXEC` is unset):

- `DAVDART_WAKE_EXEC`: path of the program. Run directly, no shell.
- `DAVDART_WAKE_EXEC_ARGS`: optional arguments, separated by single spaces (no quoting, so no argument can contain a
  space).
- `DAVDART_WAKE_COOLDOWN_SECONDS`: at most one automatic wake run per agent per window (default 60, `0` disables).
  Items arriving inside the window are not lost: they stay pending and one run covers all of them when it ends
  (count and uids as usual). The wake test is not subject to it.

When an agent with `wake: "exec"` gets new inbox items (the same rule as webhooks: only items created after the
setting was made, once each, retries with backoff, `failed` after 8 attempts), the server waits a few seconds so
items opened together count once, then runs the program once, detached from the other agents' deliveries. One run at
a time per agent (the wake test shares that lock and answers 429 while a run is active) and at most 2 runs at once
across all agents. After 120 s the program gets SIGTERM, and 2 s later SIGKILL, together with its descendants found
through /proc (Linux, best effort: a child that detaches with `setsid` or double-forks away is not found). The
program gets only this environment, plus `PATH` and `HOME` inherited from the server:

- `DAVDART_AGENT`: the agent name (validated, `[a-z0-9._-]`).
- `DAVDART_EVENT`: `inbox`, or `ping` for the test (`POST /agents-api/agents/{name}/wake/test`, which returns
  `{ok, status, error}` with `error` one of `not_configured`, `failed`, `timeout`).
- `DAVDART_ITEM_UIDS`: comma-separated item uids (empty for `ping`).
- `DAVDART_ITEM_COUNT`: how many.

API: `PATCH /agents-api/agents/{name}` with `{"wake":"exec"}` or `{"wake":null}`; agent views carry
`wake: "exec" | "webhook" | null`; the list response carries `wakeExec: true|false`. An agent has a webhook or
automatic wake, never both: setting one clears the other.

Example for Maus: `~/workspace/config/server/davdart-hook/wake-maus.sh` takes the bot from `DAVDART_AGENT`, sends
it one message into a standing "davdart inbox" thread and exits 0. Set `DAVDART_WAKE_EXEC` to that script's full path
in the web server's environment (for example in its systemd unit) and restart the web server.

Security: the program path comes only from the server's environment, never from the API or an agent. Agent names and
uids are validated before they reach the environment (a name or uid with anything outside the allowed characters is
refused and nothing runs). No title, comment text or other free text is ever passed, so a hostile item cannot inject
into the program. The environment is minimal (`PATH`, `HOME`, the four `DAVDART_*` values), there is no shell, and
output is discarded. Treat the program like any script the server user can run: keep it owned by that user and not
writable by others.

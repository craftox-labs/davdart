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

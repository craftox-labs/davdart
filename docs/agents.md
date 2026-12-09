# Agents and their Spaces

An agent is an entry in the agents file (`davdart agents`, or Settings > Agents in the app): a name, a role
(reader, contributor, lead), a token and an optional wake-up. See `docs/webhooks.md` for delivery.

## Scope: which Spaces an agent may use

Each agent can be limited to a set of Spaces (CalDAV collections). The MCP enforces it; the agent cannot widen it.

- Stored as `spaces`, a list of collection hrefs as the server reports them (`/user/space/`), in the agent's
  entry. This is the grant list: it is meant to carry over unchanged when agents become accounts with grants.
- Field absent: legacy, every Space (existing agents keep working). `null` in the API means the same.
  Present and empty (`[]`): no Space at all.
- The role still applies inside the allowed Spaces.

What the MCP does for an agent with a list:

- Every tool that takes `collection` (list, get, create, update, move, delete, comment, inbox, history,
  overview, members) refuses a Space outside the list. The error names the Spaces it may use and says how to
  ask: leave a comment or an inbox item for a human in one of them.
- With no `collection`, the configured collection is used if it is in the list, else the first Space of the list.
- `collections` (action list) shows only the allowed Spaces; `overview` adds `yourSpaces`. The tool text
  tells the agent its access is limited.
- `external` targets on comment and inbox are refused (a bare uid could point into another Space).
- A change in the agents file applies on the next tool call. Revoking an agent works as before.
- A limited agent needs the collection service (the normal setup); without it the call fails closed.

## Setting it

CLI:

    davdart agents add NAME --role reader --spaces /user/work/,/user/home/
    davdart agents spaces NAME /user/work/        # a new list
    davdart agents spaces NAME all                # no limit
    davdart agents spaces NAME none               # no Space
    davdart agents list                           # shows the scope

Web API (`/agents-api/`): `GET` agent views carry `spaces` (null = all); `POST agents` accepts `spaces`;
`PATCH agents/{name}` accepts `{"spaces": [...]}` or `{"spaces": null}`. Hrefs are checked against the
caller's own collections on the Radicale (400 `unknown Space` otherwise) and stored as the path the server
reports; a leading `/dav/` of the app proxy is accepted.

App: Add agent (step 1) and Edit have an Access section: an All Spaces box, or one box per server Space
(default: only the open Space). The roster row shows "All Spaces", "No Spaces", "1 Space" or "N Spaces".
Spaces that only exist on the device cannot be granted.

## Conventions

A note tagged `conventions` is the house rules for where it lives. The MCP `overview` result has a
`conventions` list of `{uid, title, folder, project?}`: notes tagged `conventions` anywhere in the Space
outside Projects/<p>, and, when `overview` is called with `project`, also those inside that project's folder
(`project` is then the project title). Agents read them (`get`) before writing and comment instead of editing
them unless asked. The list follows the agent's Space scope. The instructions also tell agents that a wake
may carry only a count of new inbox items: open inbox, handle each, then stop. They also say to mention someone only when you need them to act (acknowledgements, thanks and FYIs are
plain comments without mentions, since every mention wakes the person), and to close an inbox item as soon as it is
answered or handled, closing stale ones already handled when waking, before new work.

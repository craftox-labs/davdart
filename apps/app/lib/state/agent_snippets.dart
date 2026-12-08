import 'dart:convert';

/// The copy-paste ways to connect an agent to the board's MCP server. Every
/// snippet carries the real [url] and [token], so one paste is enough.

/// The JSON a generic MCP client takes: the URL and a bearer header.
String mcpClientJson(String url, String token) => const JsonEncoder.withIndent(
  '  ',
).convert({
  'mcpServers': {
    'davdart': {
      'url': url,
      'headers': {'Authorization': 'Bearer $token'},
    },
  },
});

/// The one line that adds the server to Claude Code.
String claudeCodeCommand(String url, String token) =>
    'claude mcp add --transport http davdart $url '
    '--header "Authorization: Bearer $token"';

/// A curl call that proves the URL and token work (an MCP initialize).
String curlCheck(String url, String token) =>
    'curl -sS -X POST $url '
    '-H "Authorization: Bearer $token" '
    '-H "Content-Type: application/json" '
    '-H "Accept: application/json, text/event-stream" '
    '-d \'{"jsonrpc":"2.0","id":1,"method":"initialize","params":'
    '{"protocolVersion":"2025-03-26","capabilities":{},'
    '"clientInfo":{"name":"curl","version":"0"}}}\'';

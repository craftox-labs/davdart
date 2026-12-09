import 'dart:async';

import 'package:flutter/foundation.dart';

import '../data/agents_api.dart';

/// Where the roster stands.
enum RosterStatus { idle, loading, ready, unavailable, failed }

/// The agents of the connected server, cached for the session and refreshed
/// after every change. The assignee pickers read [names]; the Agents screen
/// reads everything. An unavailable endpoint (no web host, 404) is a state,
/// not an error: the feature shows an explanation and the pickers list no
/// agents.
class AgentsRoster extends ChangeNotifier {
  AgentsRoster(this._api);

  final AgentsApi Function() _api;

  RosterStatus status = RosterStatus.idle;
  List<Agent> agents = const [];

  /// Why the last load failed or the feature is unavailable.
  String? message;

  /// The MCP address the server last handed out (a rotate does not repeat it).
  String? mcpUrl;
  String? mcpLocalUrl;

  /// Whether the server can wake agents itself (`DAVDART_WAKE_EXEC` is set).
  bool wakeExec = false;

  bool _loading = false;
  bool _disposed = false;

  @override
  void notifyListeners() {
    if (!_disposed) super.notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }

  /// The agent names, sorted.
  Set<String> get names => {for (final a in agents) a.name};

  bool get available => status != RosterStatus.unavailable;

  /// Loads once; later calls keep the cache until [refresh].
  Future<void> ensureLoaded() =>
      status == RosterStatus.idle ? refresh() : Future.value();

  Future<void> refresh() async {
    if (_loading) return;
    _loading = true;
    status = RosterStatus.loading;
    notifyListeners();
    try {
      final api = _api();
      agents = await api.list()
        ..sort((a, b) => a.name.compareTo(b.name));
      wakeExec = api.wakeExec;
      status = RosterStatus.ready;
      message = null;
    } on AgentsUnavailable catch (e) {
      agents = const [];
      status = RosterStatus.unavailable;
      message = e.message;
    } on AgentsApiException catch (e) {
      status = RosterStatus.failed;
      message = e.message;
    } catch (e) {
      status = RosterStatus.failed;
      message = 'Could not load agents: $e';
    } finally {
      _loading = false;
    }
    notifyListeners();
  }

  /// Runs a change, then refreshes the roster. The error is the caller's.
  Future<T> change<T>(Future<T> Function(AgentsApi api) run) async {
    final r = await run(_api());
    if (r is AgentGrant && r.mcpUrl != null) mcpUrl = r.mcpUrl;
    if (r is AgentGrant && r.mcpLocalUrl != null) mcpLocalUrl = r.mcpLocalUrl;
    unawaited(refresh());
    return r;
  }
}

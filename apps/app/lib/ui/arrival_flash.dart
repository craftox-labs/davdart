import 'package:flutter/widgets.dart';

import '../state/app_state.dart';
import 'motion.dart';

/// Flashes [child] (an item's page) once when item [uid] arrives there after
/// [AppState.markArrival], that is, when it was opened from a Home row or an
/// inbox link. Any other way of opening the page shows no flash.
class ArrivalFlash extends StatefulWidget {
  const ArrivalFlash({
    super.key,
    required this.state,
    required this.uid,
    required this.child,
  });

  final AppState state;
  final String uid;
  final Widget child;

  @override
  State<ArrivalFlash> createState() => _ArrivalFlashState();
}

class _ArrivalFlashState extends State<ArrivalFlash> {
  int _seq = 0;
  bool _active = false;

  void _check() {
    if (widget.state.takeArrival(widget.uid)) {
      _active = true;
      _seq++;
    }
  }

  @override
  void initState() {
    super.initState();
    widget.state.addListener(_onChange);
    _check();
  }

  void _onChange() {
    final before = _seq;
    _check();
    if (_seq != before && mounted) setState(() {});
  }

  @override
  void didUpdateWidget(ArrivalFlash old) {
    super.didUpdateWidget(old);
    if (old.state != widget.state) {
      old.state.removeListener(_onChange);
      widget.state.addListener(_onChange);
    }
    if (old.uid != widget.uid) _check();
  }

  @override
  void dispose() {
    widget.state.removeListener(_onChange);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      ArrivalHighlight(active: _active, trigger: _seq, child: widget.child);
}

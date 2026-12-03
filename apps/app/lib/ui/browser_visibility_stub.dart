/// Non-web builds have no page visibility event. The returned function stops
/// observing; it does nothing here.
void Function() observePageVisibility(void Function(bool visible) onChange) =>
    () {};

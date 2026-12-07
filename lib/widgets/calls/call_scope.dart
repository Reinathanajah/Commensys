import 'package:flutter/widgets.dart';

import '../../services/calls/call_signaling_controller.dart';

/// Inherited accessor allowing nested dialogs (Event Detail / Profile) to trigger calls cleanly.
class CallScope extends InheritedNotifier<CallSignalingController> {
  const CallScope({
    super.key,
    required CallSignalingController? controller,
    required super.child,
  }) : super(notifier: controller);

  static CallSignalingController? maybeOf(BuildContext context) {
    return context.dependOnInheritedWidgetOfExactType<CallScope>()?.notifier;
  }
}

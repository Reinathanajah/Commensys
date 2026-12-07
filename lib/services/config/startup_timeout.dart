import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

bool get isTestBindingRuntime =>
    !kIsWeb && WidgetsBinding.instance.runtimeType.toString().contains('TestWidgetsFlutterBinding');

Future<T> runWithStartupTimeout<T>(Future<T> future, Duration limit) =>
    isTestBindingRuntime ? future : future.timeout(limit);

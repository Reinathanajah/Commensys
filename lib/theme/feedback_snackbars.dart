import 'package:flutter/material.dart';

/// Shared white confirmation SnackBar with forest-green text for community event dispatch & status actions.
SnackBar buildEventSuccessSnackBar(String message) {
  return SnackBar(
    backgroundColor: Colors.white,
    elevation: 0,
    content: Text(
      message,
      style: const TextStyle(
        fontFamily: 'Arial',
        color: Color(0xFF14532D),
        fontSize: 13.5,
        fontWeight: FontWeight.w700,
      ),
    ),
  );
}

import 'package:flutter/widgets.dart';

/// Whether a text field (an [EditableText]) currently has the keyboard focus.
bool isTyping() {
  final context = FocusManager.instance.primaryFocus?.context;
  if (context == null) return false;
  // EditableText attaches its focus node to its own context.
  return context.widget is EditableText ||
      context.findAncestorWidgetOfExactType<EditableText>() != null;
}

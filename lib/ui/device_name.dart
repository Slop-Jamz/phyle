import 'package:material_ui/material_ui.dart';

import '../state/phyle_controller.dart';

Future<void> editDeviceName(
  BuildContext context,
  PhyleController controller,
) async {
  final text = TextEditingController(text: controller.deviceName);
  final name = await showDialog<String>(
    context: context,
    builder: (context) => AlertDialog(
      title: const Text('Device name'),
      content: TextField(
        controller: text,
        autofocus: true,
        decoration: const InputDecoration(
          hintText: 'How this device appears to nearby senders',
        ),
        onSubmitted: (name) => Navigator.pop(context, name),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(context, text.text),
          child: const Text('Save'),
        ),
      ],
    ),
  );
  if (name != null) await controller.setDeviceName(name);
}

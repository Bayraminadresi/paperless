import 'package:material_ui/material_ui.dart';

/// Asks for a new title. Returns the trimmed title, or null if cancelled.
/// [label] alanın adı ("Belge adı", "Klasör adı").
Future<String?> showRenameDialog(
  BuildContext context,
  String current, {
  String label = 'Belge adı',
}) {
  return showDialog<String>(
    context: context,
    builder: (_) => _RenameDialog(current: current, label: label),
  );
}

class _RenameDialog extends StatefulWidget {
  const _RenameDialog({required this.current, required this.label});

  final String current;
  final String label;

  @override
  State<_RenameDialog> createState() => _RenameDialogState();
}

class _RenameDialogState extends State<_RenameDialog> {
  late final TextEditingController _controller;
  String? _error;

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(text: widget.current);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _submit() {
    final title = _controller.text.trim();
    if (title.isEmpty) {
      setState(() => _error = 'Ad boş olamaz');
      return;
    }
    Navigator.of(context).pop(title);
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Yeniden adlandır'),
      content: TextField(
        controller: _controller,
        autofocus: true,
        decoration: InputDecoration(labelText: widget.label, errorText: _error),
        onSubmitted: (_) => _submit(),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('İptal'),
        ),
        FilledButton(onPressed: _submit, child: const Text('Kaydet')),
      ],
    );
  }
}

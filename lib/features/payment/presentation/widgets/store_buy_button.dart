import 'package:flutter/material.dart';
import '../../../../core/responsive/responsive_extensions.dart';

/// Full-width primary purchase button with a store icon. While [isBusy] it
/// is disabled and shows a spinner in place of the label.
class StoreBuyButton extends StatelessWidget {
  const StoreBuyButton({
    super.key,
    required this.label,
    required this.icon,
    required this.isBusy,
    required this.onPressed,
  });

  final String label;
  final IconData icon;
  final bool isBusy;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: double.infinity,
      height: context.sp(52),
      child: ElevatedButton.icon(
        onPressed: isBusy ? null : onPressed,
        icon: Icon(icon),
        label: isBusy
            ? SizedBox.square(
                dimension: context.sp(22),
                child: const CircularProgressIndicator(
                  strokeWidth: 2,
                  color: Colors.white,
                ),
              )
            : Text(label),
      ),
    );
  }
}

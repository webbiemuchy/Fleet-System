import 'package:material_ui/material_ui.dart';

class MxmWordmark extends StatelessWidget {
  const MxmWordmark({this.fontSize = 48, super.key});

  final double fontSize;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        child: RichText(
          text: TextSpan(
            style: TextStyle(
              color: Colors.white,
              fontSize: fontSize * .78,
              fontWeight: FontWeight.w800,
              letterSpacing: .5,
              height: 1.1,
            ),
            children: const [
              TextSpan(text: 'M'),
              TextSpan(text: 'x', style: TextStyle(color: Color(0xFFF2B544))),
              TextSpan(text: 'M'),
            ],
          ),
        ),
      );
}

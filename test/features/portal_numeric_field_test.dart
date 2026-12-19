import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:generator_portal/views/widgets/portal_numeric_field.dart';

void main() {
  testWidgets(
    'numeric editing stays LTR and preserves insertion/deletion offsets',
    (tester) async {
      final value = TextEditingController();
      addTearDown(value.dispose);
      await tester.pumpWidget(
        MaterialApp(
          home: Directionality(
            textDirection: TextDirection.rtl,
            child: Scaffold(
              body: Column(
                children: [
                  PortalNumericField(
                    controller: value,
                    keyboardType: TextInputType.phone,
                  ),
                  const PortalNumericField(key: Key('name')),
                ],
              ),
            ),
          ),
        ),
      );
      final phone = find.byType(TextField).first;
      await tester.showKeyboard(phone);
      expect(
        tester
            .widget<EditableText>(find.byType(EditableText).first)
            .textDirection,
        TextDirection.ltr,
      );
      expect(
        Directionality.of(tester.element(find.byType(EditableText).last)),
        TextDirection.rtl,
      );

      Future<void> update(String input, int offset, String result) async {
        tester.testTextInput.updateEditingValue(
          TextEditingValue(
            text: input,
            selection: TextSelection.collapsed(offset: offset),
          ),
        );
        await tester.pump();
        expect(value.text, result);
        expect(value.selection.baseOffset, offset);
      }

      await update('001', 3, '001');
      await update('00٩1', 3, '0091');
      await update('001', 2, '001');
      await update('00١٢1', 4, '00121');
    },
  );

  testWidgets(
    'Android price focus allows replacing a value or tapping to edit inside it',
    (tester) async {
      final value = TextEditingController(text: '123.45');
      addTearDown(value.dispose);
      await tester.pumpWidget(
        MaterialApp(
          home: Directionality(
            textDirection: TextDirection.rtl,
            child: Scaffold(
              body: PortalNumericField(
                controller: value,
                keyboardType:
                    const TextInputType.numberWithOptions(decimal: true),
                selectAllOnFocus: true,
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.byType(TextField));
      await tester.pumpAndSettle();
      expect(
          value.selection, const TextSelection(baseOffset: 0, extentOffset: 6));

      final render = tester
          .state<EditableTextState>(find.byType(EditableText))
          .renderEditable;
      final middle = render.getLocalRectForCaret(const TextPosition(offset: 2));
      await tester.tapAt(render.localToGlobal(middle.center));
      await tester.pumpAndSettle();
      expect(value.selection, const TextSelection.collapsed(offset: 2));
      tester.testTextInput.updateEditingValue(
        const TextEditingValue(
          text: '12٤3.45',
          selection: TextSelection.collapsed(offset: 3),
        ),
      );
      await tester.pump();
      expect(value.text, '1243.45');
      expect(value.selection, const TextSelection.collapsed(offset: 3));
    },
    variant: const TargetPlatformVariant({TargetPlatform.android}),
  );
}

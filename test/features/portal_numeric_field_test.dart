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
}

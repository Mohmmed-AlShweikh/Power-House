# Subscriber activation

The subscriber confirms their sign-in email, chooses their generator, and enters
one field: **رقم الاشتراك**. No SMS, activation code, or phone number is required.
Numeric identifiers have no fixed width: `002`, `1000`, and `103212` are
distinct valid examples. Keep the Excel column stored as text to preserve initial
zeros. Arabic-Indic digits are normalized without dropping zeros.

## Enable a previously imported numeric identifier

1. The generator owner opens **المشتركون** and locates the existing record.
2. Open its menu, choose **تحديد بريد التفعيل**, and enter the email address
   the subscriber will verify on sign-up. Do not enter an address you do not
   know belongs to the intended subscriber. No need to import the Excel file again.
3. The subscriber verifies that address and enters their original number.
   If the address or number does not match, activation stays pending and can be
   retried without re-registering. The linking operation is one-time and atomic.

Firestore checks the verified email claim, the selected generator, and the
unlinked subscriber record before granting access. A short number itself does
not authorize anyone to view a subscriber's data, even after email verification
with an unrelated address. The authorized email isn't published in worker views
or a searchable directory. New access does not rewrite historic financial data.

Previously linked accounts are unchanged. Existing high-entropy private
identifiers prepared on the earlier branch remain claimable as legacy values.
The previously disclosed short numbers do not become credentials. QR labels
continue to contain only the subscriber's name and opaque meter QR payload.

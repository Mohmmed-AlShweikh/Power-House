# Private subscription number activation

New subscribers confirm their email, choose their generator through the existing
setup, then enter **one field**, `رقم الاشتراك`. Phone contact is optional for
subscribers and does not participate in activation. If the owner has not imported
a matching eligible record, the account remains pending and can retry without a
new signup. Existing links and older accounts keep their current access.

Use private, randomly issued identifiers in the existing subscription-number
column: at least 16 mixed letters/digits, 18 letters, or 20 digits (hyphens
are accepted but do not count toward this length). Give each identifier only to that subscriber. Case does not affect the
match; short numbers such as `001` still import for billing but cannot grant an
account access to anyone's data. Never reuse IDs visible on old stickers or ones
shared with anyone besides the subscriber.

Fresh Excel imports prepare eligible numbers automatically. The owner can prepare
eligible older imported rows under **المشتركون → تهيئة أرقام الاشتراك الخاصة**
between rounds, after verifying the numbers are still private. This prepares the rows, not links
to a person. Linked private identifiers cannot be changed by an ordinary edit.

Firestore claims are one-time, atomic and scoped to the selected generator;
they are not written by a cloud function. QR labels print only the name and
unchanged opaque QR; reader lookups do not expose private numbers on new records.
Published historic invoices and payment records are visible immediately to the
linked account without rewriting past financial records.

Deploy rules/indexes **only to a test project** when ready to test a local APK.
This branch does not deploy Firebase, add server functions, send any SMS or
build an APK. On-device save, print, and scan are tested separately on Android.

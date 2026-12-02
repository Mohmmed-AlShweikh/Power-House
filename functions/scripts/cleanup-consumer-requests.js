const {initializeApp} = require("firebase-admin/app");
const {getFirestore, FieldPath} = require("firebase-admin/firestore");

const args = process.argv.slice(2);
const project = args[args.indexOf("--project") + 1];
const apply = args.includes("--apply");
if (!args.includes("--project") || !/^[a-z][a-z0-9-]+$/.test(project ?? "")) {
  throw new Error("Pass --project PROJECT_ID. Add --apply only after reviewing the dry run.");
}

initializeApp({projectId: project});
const db = getFirestore();
const archivedAlertTypes = ["newConsumerRequest", "requestApproved", "requestRejected"];
const retiredProfile = (data) =>
  ["user", "consumer"].includes(data?.role) &&
  ["pending", "rejected"].includes(data.status);

async function visit(query, handle) {
  let cursor;
  const ordered = query.orderBy(FieldPath.documentId()).limit(100);
  while (true) {
    const page = await (cursor ? ordered.startAfter(cursor) : ordered).get();
    if (page.empty) return;
    for (const document of page.docs) await handle(document);
    cursor = page.docs.at(-1);
  }
}

async function main() {
  let profiles = 0;
  let alerts = 0;
  await visit(db.collection("users").where("status", "in", ["pending", "rejected"]), async (document) => {
    if (!retiredProfile(document.data())) return;
    const link = db.collection("billingLinks").doc(document.id);
    const removed = apply
      ? await db.runTransaction(async (transaction) => {
        const [profile, existingLink] = await transaction.getAll(document.ref, link);
        if (!retiredProfile(profile.data()) || existingLink.exists) return false;
        transaction.delete(document.ref);
        return true;
      })
      : !(await link.get()).exists;
    if (removed) profiles++;
  });
  await visit(db.collection("alerts").where("type", "in", archivedAlertTypes), async (document) => {
    if (apply) await document.ref.delete({lastUpdateTime: document.updateTime});
    alerts++;
  });
  console.log(JSON.stringify({project, mode: apply ? "apply" : "dry-run", profiles, alerts}));
}

main().catch((error) => {
  console.error(error.message);
  process.exitCode = 1;
});

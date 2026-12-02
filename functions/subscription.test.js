const {test, before} = require("node:test");
const assert = require("node:assert/strict");
const {initializeApp} = require("firebase-admin/app");
const {getFirestore} = require("firebase-admin/firestore");
const {getAuth} = require("firebase-admin/auth");
const {claim, cooldownMs} = require("./subscription");

const project = "demo-generator-portal";
if (process.env.FIRESTORE_EMULATOR_HOST !== "127.0.0.1:8089" ||
    process.env.FIREBASE_AUTH_EMULATOR_HOST !== "127.0.0.1:9099") {
  throw new Error("Run these tests against the local demo emulators");
}
initializeApp({projectId: project});
const db = getFirestore();
const auth = getAuth();
const endpoint = `http://127.0.0.1:5001/${project}/us-central1`;
const error = "تعذّر إتمام العملية. تحقق من البيانات وحاول لاحقًا.";

async function account(name, verified = true) {
  const email = `${name}@example.test`;
  const password = "LongPassword123";
  const {uid} = await auth.createUser({email, password, emailVerified: verified});
  const response = await fetch(
    "http://127.0.0.1:9099/identitytoolkit.googleapis.com/v1/accounts:signInWithPassword?key=emulator",
    {method: "POST", headers: {"Content-Type": "application/json"},
      body: JSON.stringify({email, password, returnSecureToken: true})});
  assert.equal(response.status, 200);
  return {uid, email, idToken: (await response.json()).idToken};
}

async function invoke(name, user, data) {
  const response = await fetch(`${endpoint}/${name}`, {
    method: "POST",
    headers: {"Content-Type": "application/json", Authorization: `Bearer ${user.idToken}`},
    body: JSON.stringify({data}),
  });
  return response.json();
}

async function sticker(number) {
  const token = number.padStart(22, "A");
  const subscriberId = `sub-${number}`;
  const generatorId = "qr-generator";
  const batch = db.batch();
  batch.set(db.doc(`qrIndex/${token}`), {generatorId, subscriberId, subscriptionNumber: number});
  batch.set(db.doc(`generators/${generatorId}/consumers/${number}`), {
    generatorId, subscriptionNumber: number, qrToken: token, name: "اسم خاص",
  });
  batch.set(db.doc(`billingSubscribers/${subscriberId}`), {
    generatorId, active: true, number, name: "اسم خاص", userId: "",
  });
  batch.set(db.doc(`accountBalances/${subscriberId}`), {generatorId, subscriberId, userId: ""});
  batch.set(db.doc(`cycleBills/bill-${number}`), {generatorId, subscriberId, userId: "", amountAgorot: 2000});
  batch.set(db.doc(`cyclePayments/payment-${number}`), {generatorId, subscriberId, userId: "", amountAgorot: 1000});
  await batch.commit();
  return {token, subscriptionNumber: number};
}

let owner;
before(async () => {
  owner = await account("meter-owner");
  await db.doc(`users/${owner.uid}`).set({
    role: "generator_owner", status: "approved", generatorId: "qr-generator",
  });
  await db.doc("generators/qr-generator").set({
    ownerUid: owner.uid, status: "approved", subscriptionStatus: "active",
  });
});

test("verified consumer claims through the callable and no name is returned", async () => {
  const user = await account("valid");
  const data = await sticker("0042");
  assert.deepEqual(await invoke("claimSubscription", user, data), {result: {ok: true}});
  assert.deepEqual((await db.doc(`billingLinks/${user.uid}`).get()).data(),
    {generatorId: "qr-generator", subscriberId: "sub-0042"});
  assert.equal((await db.doc("cycleBills/bill-0042").get()).data().userId, user.uid);
});

test("wrong number, unknown token, and occupied subscriber give identical responses", async () => {
  const user = await account("invalid");
  const data = await sticker("0043");
  const denied = {error: {status: "FAILED_PRECONDITION", message: error}};
  assert.deepEqual(await invoke("claimSubscription", user, {...data, subscriptionNumber: "999"}), denied);
  assert.deepEqual(await invoke("claimSubscription", user, {...data, token: "X".repeat(22)}), denied);
  const first = await account("occupied");
  assert.deepEqual(await invoke("claimSubscription", first, data), {result: {ok: true}});
  assert.deepEqual(await invoke("claimSubscription", user, data), denied);
  assert.equal((await db.doc(`billingLinks/${user.uid}`).get()).exists, false);
});

test("concurrent first claim wins; owner can unlink, audit and re-link", async () => {
  const data = await sticker("0044");
  const people = [await account("racer-a"), await account("racer-b")];
  const results = await Promise.all(people.map((user) => invoke("claimSubscription", user, data)));
  assert.equal(results.filter((response) => response.result?.ok).length, 1);
  const winner = people[results.findIndex((response) => response.result?.ok)];
  const next = people.find((user) => user !== winner);
  assert.equal((await invoke("unlinkSubscription", winner, {subscriberId: "sub-0044"})).error.message, error);
  assert.deepEqual(await invoke("unlinkSubscription", owner, {subscriberId: "sub-0044"}), {result: {ok: true}});
  assert.equal((await db.doc(`billingLinks/${winner.uid}`).get()).exists, false);
  assert.equal((await db.doc(`users/${winner.uid}`).get()).data().subscriptionStatus, "inactive");
  const event = (await db.collection("subscriptionUnlinkAudit").where("subscriberId", "==", "sub-0044").get()).docs[0].data();
  assert.equal(event.unlinkedBy, owner.uid);
  assert.equal(event.previousUid, winner.uid);
  assert.ok(event.unlinkedAt.toMillis() > 0);
  assert.deepEqual(await invoke("claimSubscription", next, data), {result: {ok: true}});
  assert.equal((await db.doc("cyclePayments/payment-0044").get()).data().userId, next.uid);
});

test("five failed attempts block valid claims until cooldown", async () => {
  const user = await account("cooldown");
  const data = await sticker("0045");
  const now = Date.now();
  for (let attempt = 0; attempt < 5; attempt++) {
    const result = await invoke("claimSubscription", user, {...data, subscriptionNumber: "wrong"});
    assert.equal(result.error.message, error);
  }
  assert.equal((await invoke("claimSubscription", user, data)).error.message, error);
  assert.ok((await db.doc(`subscriptionClaimAttempts/${user.uid}`).get()).data().blockedUntil > now);
  assert.deepEqual(await claim(db, user.uid, user.email, data, Date.now() + cooldownMs + 1000), {ok: true});
});

test("unverified email cannot call the claim function", async () => {
  const user = await account("unverified", false);
  const result = await invoke("claimSubscription", user, await sticker("0046"));
  assert.equal(result.error.message, error);
  assert.equal((await db.doc(`billingLinks/${user.uid}`).get()).exists, false);
});

test("legacy cleanup keeps owner registration and Firebase Auth accounts", async () => {
  const {execFileSync} = require("node:child_process");
  const user = await account("legacy-pending");
  const pendingOwner = await account("cleanup-owner");
  await db.doc(`users/${user.uid}`).set({role: "user", status: "pending"});
  await db.doc(`users/${pendingOwner.uid}`).set({role: "generator_owner", status: "pending"});
  await db.doc("alerts/old-join").set({type: "newConsumerRequest"});
  await db.doc("alerts/owner-request").set({type: "newOwnerRequest"});
  const cleanup = (...flags) => JSON.parse(execFileSync(process.execPath,
    [require.resolve("./scripts/cleanup-consumer-requests"), "--project", project, ...flags], {encoding: "utf8"}));
  assert.ok(cleanup().profiles >= 1);
  assert.ok((await db.doc(`users/${user.uid}`).get()).exists);
  assert.ok(cleanup("--apply").profiles >= 1);
  assert.equal((await db.doc(`users/${user.uid}`).get()).exists, false);
  assert.equal((await auth.getUser(user.uid)).uid, user.uid);
  assert.equal((await db.doc("alerts/old-join").get()).exists, false);
  assert.ok((await db.doc(`users/${pendingOwner.uid}`).get()).exists);
  assert.ok((await db.doc("alerts/owner-request").get()).exists);
});

const {FieldValue} = require("firebase-admin/firestore");

const maxFailures = 5;
const cooldownMs = 15 * 60 * 1000;
const consumerRole = (data) => ["user", "consumer"].includes(data?.role);
const validId = (value) => typeof value === "string" && value.length > 0 &&
  value.length <= 1500 && !value.includes("/") && ![".", ".."].includes(value);
const activeGenerator = (data) => data?.status === "approved" && data.subscriptionStatus === "active";

function history(db, collection, generatorId, subscriberId) {
  return db.collection(collection).where("generatorId", "==", generatorId)
    .where("subscriberId", "==", subscriberId);
}

async function claim(db, uid, email, input, now = Date.now()) {
  const attempt = db.collection("subscriptionClaimAttempts").doc(uid);
  return db.runTransaction(async (tx) => {
    const throttle = (await tx.get(attempt)).data();
    if (throttle?.blockedUntil > now) return {ok: false};
    const fail = () => {
      const failures = throttle?.windowUntil > now ? throttle.failures + 1 : 1;
      tx.set(attempt, {
        failures,
        windowUntil: failures >= maxFailures ? now + cooldownMs : (throttle?.windowUntil > now ? throttle.windowUntil : now + cooldownMs),
        blockedUntil: failures >= maxFailures ? now + cooldownMs : 0,
      });
      return {ok: false};
    };

    const token = input?.token;
    const number = typeof input?.subscriptionNumber === "string" ? input.subscriptionNumber.trim() : "";
    if (typeof token !== "string" || !/^[A-Za-z0-9_-]{22}$/.test(token) ||
        !validId(number) || number.length > 80) return fail();
    const index = (await tx.get(db.collection("qrIndex").doc(token))).data();
    if (!index || index.subscriptionNumber !== number ||
        !validId(index.generatorId) || !validId(index.subscriberId)) return fail();

    const {generatorId, subscriberId} = index;
    const generator = db.collection("generators").doc(generatorId);
    const sticker = generator.collection("consumers").doc(number);
    const subscriber = db.collection("billingSubscribers").doc(subscriberId);
    const profile = db.collection("users").doc(uid);
    const link = db.collection("billingLinks").doc(uid);
    const balance = db.collection("accountBalances").doc(subscriberId);
    const [gen, qr, roster, user, previous, account] = await tx.getAll(
      generator, sticker, subscriber, profile, link, balance);
    const current = user.data();
    const row = roster.data();
    if (!activeGenerator(gen.data()) || qr.data()?.qrToken !== token ||
        qr.data()?.generatorId !== generatorId || qr.data()?.subscriptionNumber !== number ||
        row?.generatorId !== generatorId || row.number !== number || row.active !== true ||
        account.data()?.generatorId !== generatorId || account.data()?.subscriberId !== subscriberId ||
        (user.exists && (!consumerRole(current) || current.status === "suspended"))) return fail();

    if (row.userId === uid && previous.data()?.subscriberId === subscriberId &&
        previous.data()?.generatorId === generatorId &&
        current?.status === "approved" && current.subscriptionStatus === "active") {
      tx.delete(attempt);
      return {ok: true};
    }
    if (row.userId !== "" || account.data().userId !== "" || previous.exists ||
        (current?.status === "approved" && current.subscriptionStatus === "active" &&
         current.generatorId !== generatorId)) return fail();

    const [bills, payments] = await Promise.all([
      tx.get(history(db, "cycleBills", generatorId, subscriberId)),
      tx.get(history(db, "cyclePayments", generatorId, subscriberId)),
    ]);
    tx.set(profile, {
      name: current?.name || row.name, email, role: "user", generatorId,
      status: "approved", subscriptionStatus: "active", rejectionReason: "",
      subscriptionLinkRequired: true, subscriptionUnlinked: false,
      credentialVersion: 2, createdAt: current?.createdAt ?? now,
      ampereLimit: current?.ampereLimit ?? 0,
    }, {merge: true});
    tx.create(link, {generatorId, subscriberId});
    tx.update(subscriber, {userId: uid, linkPending: false});
    tx.update(balance, {userId: uid});
    for (const document of [...bills.docs, ...payments.docs]) {
      tx.update(document.ref, {userId: uid});
    }
    tx.delete(attempt);
    return {ok: true};
  });
}

async function unlink(db, ownerUid, subscriberId) {
  if (!validId(subscriberId)) return {ok: false};
  const profile = db.collection("users").doc(ownerUid);
  const subscriber = db.collection("billingSubscribers").doc(subscriberId);
  const audit = db.collection("subscriptionUnlinkAudit").doc();
  return db.runTransaction(async (tx) => {
    const [ownerSnapshot, subscriberSnapshot] = await tx.getAll(profile, subscriber);
    const owner = ownerSnapshot.data();
    const row = subscriberSnapshot.data();
    if (!owner || !["generator_owner", "admin"].includes(owner.role) ||
        owner.status !== "approved" || !validId(owner.generatorId) ||
        row?.generatorId !== owner.generatorId || !validId(row.userId)) return {ok: false};
    const {generatorId, userId} = row;
    const generator = db.collection("generators").doc(generatorId);
    const account = db.collection("users").doc(userId);
    const link = db.collection("billingLinks").doc(userId);
    const balance = db.collection("accountBalances").doc(subscriberId);
    const [gen, user, mapped, state] = await tx.getAll(generator, account, link, balance);
    if (!activeGenerator(gen.data()) || gen.data().ownerUid !== ownerUid ||
        !consumerRole(user.data()) || user.data().generatorId !== generatorId ||
        mapped.data()?.subscriberId !== subscriberId || mapped.data()?.generatorId !== generatorId ||
        state.data()?.userId !== userId) return {ok: false};
    const [bills, payments] = await Promise.all([
      tx.get(history(db, "cycleBills", generatorId, subscriberId)),
      tx.get(history(db, "cyclePayments", generatorId, subscriberId)),
    ]);
    tx.update(subscriber, {userId: "", linkPending: false});
    tx.update(balance, {userId: ""});
    tx.update(account, {subscriptionStatus: "inactive", subscriptionLinkRequired: true, subscriptionUnlinked: true});
    tx.delete(link);
    for (const document of [...bills.docs, ...payments.docs]) {
      tx.update(document.ref, {userId: ""});
    }
    tx.create(audit, {generatorId, subscriberId, previousUid: userId,
      unlinkedBy: ownerUid, unlinkedAt: FieldValue.serverTimestamp()});
    return {ok: true};
  });
}

module.exports = {claim, unlink, cooldownMs};

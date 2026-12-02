import {randomBytes} from 'node:crypto';
import {mkdirSync, readFileSync, writeFileSync} from 'node:fs';
import {join} from 'node:path';
import {fileURLToPath} from 'node:url';
import {initializeApp, cert, deleteApp} from 'firebase-admin/app';
import {getAuth} from 'firebase-admin/auth';
import {getFirestore, FieldValue} from 'firebase-admin/firestore';
import QRCode from 'qrcode';

const [project, keyPath] = process.argv.slice(2);
const emulator = keyPath === '--emulator';
if (!/^powerhouse-demo-[a-z0-9-]{3,14}$/.test(project ?? '') || !keyPath) {
  throw new Error('Usage: node seed.mjs powerhouse-demo-TEST /absolute/path/to/service-account.json');
}
let credential;
if (emulator) {
  if (process.env.FIRESTORE_EMULATOR_HOST !== '127.0.0.1:8089' ||
      process.env.FIREBASE_AUTH_EMULATOR_HOST !== '127.0.0.1:9099') {
    throw new Error('Emulator mode requires the local Firestore and Auth emulators.');
  }
} else {
  if (process.env.FIRESTORE_EMULATOR_HOST || process.env.FIREBASE_AUTH_EMULATOR_HOST) {
    throw new Error('Unset emulator host variables to seed a Firebase test project.');
  }
  const key = JSON.parse(readFileSync(keyPath, 'utf8'));
  if (key.type !== 'service_account' || key.project_id !== project) {
    throw new Error('The service account must belong to the specified demo project.');
  }
  credential = cert(key);
}
const output = fileURLToPath(new URL('./output/', import.meta.url));
mkdirSync(output, {recursive: true, mode: 0o700});
const run = randomBytes(5).toString('hex');
const gid = `spark-${run}`;
const prefix = `spark-${run}`;
const names = ['ليلى أحمد', 'عمر خالد', 'سارة محمود', 'مريم يوسف', 'أحمد حسن'];
const accounts = [
  {id: 'super', role: 'super_admin', name: 'مشرف العرض'},
  {id: 'owner', role: 'generator_owner', name: 'صاحب مولّد العرض'},
  {id: 'reader', role: 'meter_reader', name: 'قارئ العدادات'},
  ...names.map((name, index) => ({
    id: `consumer${index + 1}`, role: 'user', name,
    number: String(index + 1).padStart(4, '0'),
    token: randomBytes(16).toString('base64url'),
    subscriberId: `${prefix}-subscriber-${index + 1}`,
  })),
].map(account => ({...account, uid: `${prefix}-${account.id}`,
  email: `${prefix}-${account.id}@example.com`,
  password: randomBytes(15).toString('base64url'),
}));
const [superAdmin, owner, reader, ...consumers] = accounts;
const app = initializeApp({projectId: project, ...(credential ? {credential} : {})});
const auth = getAuth(app);
const db = getFirestore(app);
const now = Date.now();
const today = Date.parse(new Date(now).toISOString().slice(0, 10));
const priorDate = today - 10 * 86400000;
const previousRound = `${prefix}-previous`;
const openRound = `${prefix}-open`;
const settings = {
  priceAgorot: 200, minimumUnitsMilli: 0, roundingThresholdAgorot: 50,
  cycleDays: 10, unitName: 'كيلوواط ساعة',
};

function calculation(previousMilli, currentMilli) {
  const differenceMilli = currentMilli - previousMilli;
  const rawNumerator = differenceMilli * settings.priceAgorot;
  const amountAgorot = Math.floor((rawNumerator + 50000) / 100000) * 100;
  return {
    previousMilli, currentMilli, differenceMilli, rawNumerator, amountAgorot,
    minimumNumerator: 0, denominator: 1000, minimumApplied: false,
    newMeter: false, settings,
  };
}
function set(batch, collection, id, fields) {
  batch.create(db.collection(collection).doc(id), fields);
}

async function seed() {
  const batch = db.batch();
  const generator = {name: 'مولّد العرض التجريبي', sector: 'حيّ النور',
    status: 'approved', subscriptionStatus: 'active'};
  set(batch, 'generators', gid, {...generator, ownerUid: owner.uid,
    pricePerKwh: 2, isOn: true, rejectionReason: '', createdAt: now});
  set(batch, 'generatorDirectory', gid, generator);
  set(batch, 'billingSettings', gid, {...settings, generatorId: gid,
    updatedBy: owner.uid, updatedAt: FieldValue.serverTimestamp()});
  set(batch, 'meterStaff', reader.uid, {generatorId: gid, name: reader.name, active: true, inviteCode: ''});
  for (const account of accounts) {
    set(batch, 'users', account.uid, {
      role: account.role, name: account.name, email: account.email,
      status: 'approved', subscriptionStatus: 'active', credentialVersion: 2,
      generatorId: account === superAdmin ? null : gid, createdAt: now,
      phone: '0591234567', address: 'حيّ النور', ampereLimit: 0,
      ...(account.role === 'user' ? {subscriptionLinkRequired: true} : {}),
    });
  }
  const round = (date, status, roster) => ({
    generatorId: gid, date, status, cycleDays: settings.cycleDays,
    settings, subscriberIds: roster.map(account => account.subscriberId), createdBy: owner.uid,
  });
  set(batch, 'billingRounds', previousRound, round(priorDate, 'closed', consumers.slice(0, 1)));
  set(batch, 'billingRounds', openRound, round(today, 'open', consumers));
  set(batch, 'readerRounds', gid, {generatorId: gid, roundId: openRound, status: 'open',
    date: today, lastClosedDate: priorDate, cycleDays: settings.cycleDays, settings});

  const issued = calculation(90000, 100000);
  for (const [index, account] of consumers.entries()) {
    const {subscriberId, uid, name, number, token} = account;
    const previousMilli = 100000 + index * 10000;
    const hasDraft = index < 2;
    const priorBalance = index === 0 ? issued.amountAgorot : 0;
    const assignment = {generatorId: gid, readerUid: reader.uid, roundId: openRound,
      name, address: 'حيّ النور', number, previousMilli, averageMilli: index === 0 ? 10000 : 0};
    batch.create(db.doc(`generators/${gid}/consumers/${number}`), {
      generatorId: gid, name, subscriptionNumber: number, qrToken: token,
      createdAt: FieldValue.serverTimestamp(),
    });
    set(batch, 'qrIndex', token, {generatorId: gid, subscriptionNumber: number, subscriberId});
    set(batch, 'billingLinks', uid, {generatorId: gid, subscriberId});
    set(batch, 'billingSubscribers', subscriberId, {
      generatorId: gid, name, number, phone: '0591234567', address: 'حيّ النور',
      previousMilli, averageMilli: assignment.averageMilli,
      recentDifferences: index === 0 ? [10000] : [], readerUid: reader.uid,
      active: true, lastRoundId: index === 0 ? previousRound : '', linkPending: false, userId: uid,
    });
    const currentMilli = previousMilli + 7000 + index * 1000;
    set(batch, 'accountBalances', subscriberId, {generatorId: gid, subscriberId,
      userId: uid, billedAgorot: priorBalance, collectedAgorot: 0,
      lastReadingMilli: hasDraft ? currentMilli : previousMilli,
      lastReadingRoundId: hasDraft ? openRound : (index === 0 ? previousRound : ''),
    });
    const readingId = `${openRound}_${subscriberId}`;
    set(batch, 'meterAssignments', readingId, assignment);
    if (hasDraft) {
      const calc = calculation(previousMilli, currentMilli);
      set(batch, 'meterReadings', readingId, {
        generatorId: gid, subscriberId, roundId: openRound, readerUid: reader.uid,
        previousMilli, currentMilli, confirmedJump: false, updatedBy: reader.uid,
        updatedAt: FieldValue.serverTimestamp(), lockedByReader: true,
        draftBill: {status: 'draft', differenceMilli: calc.differenceMilli,
          priceAgorot: settings.priceAgorot, amountAgorot: calc.amountAgorot,
          previousBalanceAgorot: priorBalance, totalAgorot: calc.amountAgorot + priorBalance},
      });
    }
  }
  const first = consumers[0];
  const billId = `${previousRound}_${first.subscriberId}`;
  const paymentId = `${billId}_1`;
  set(batch, 'meterAssignments', billId, {generatorId: gid, readerUid: reader.uid,
    roundId: previousRound, name: first.name, address: 'حيّ النور', number: first.number,
    previousMilli: issued.previousMilli, averageMilli: 0});
  set(batch, 'meterReadings', billId, {generatorId: gid, readerUid: reader.uid,
    roundId: previousRound, subscriberId: first.subscriberId,
    previousMilli: issued.previousMilli, currentMilli: issued.currentMilli,
    confirmedJump: false, updatedBy: reader.uid, updatedAt: FieldValue.serverTimestamp()});
  set(batch, 'cycleBills', billId, {
    generatorId: gid, roundId: previousRound, subscriberId: first.subscriberId, userId: first.uid,
    name: first.name, date: priorDate, snapshot: issued, previousBalanceAgorot: 0,
    amountAgorot: issued.amountAgorot, paidAgorot: 0, paymentSequence: 1,
    pendingPaymentId: paymentId, published: true, publicationRecipient: first.uid,
    status: 'unpaid', revision: 0,
  });
  set(batch, 'cyclePayments', paymentId, {
    generatorId: gid, billId, roundId: previousRound, subscriberId: first.subscriberId,
    userId: first.uid, amountAgorot: 1000, date: now, reference: 'DEMO-001',
    method: 'cash', status: 'pending', sequence: 1, submittedAt: FieldValue.serverTimestamp(),
  });
  set(batch, 'alerts', `cycle_${billId}`, {
    generatorId: gid, userId: first.uid, type: 'newBill', read: false, createdAt: now,
    title: 'فاتورة جولة جديدة', body: 'تم إصدار فاتورة قراءة تجريبية.',
  });
  set(batch, 'alerts', `payment_${paymentId}`, {
    generatorId: gid, userId: owner.uid, type: 'paymentSubmitted', paymentId,
    read: false, createdAt: now, title: 'دفعة بانتظار المراجعة', body: 'توجد دفعة تجريبية للمراجعة.',
  });
  set(batch, 'financeControl', gid, {generatorId: gid, generation: 'initial',
    locked: false, token: '', startedAt: 0});
  const day = new Date(priorDate).toISOString().slice(0, 10);
  for (const [kind, key] of [['total', 'all'], ['month', day.slice(0, 7)], ['day', day], ['round', previousRound]]) {
    set(batch, 'financeSummaries', `${gid}_initial_${kind}_${key}`, {
      generatorId: gid, generation: 'initial', kind, key,
      billedAgorot: issued.amountAgorot, outstandingAgorot: issued.amountAgorot,
      collectedAgorot: 0, costAgorot: 0, fuelAgorot: 0, maintenanceAgorot: 0,
      wagesAgorot: 0, equipmentAgorot: 0, otherAgorot: 0,
    });
  }
  const cards = await Promise.all(consumers.map(async ({name, number, token}) => `
    <article><h2>${name}</h2><img src="${await QRCode.toDataURL(token, {width: 300})}" alt="رمز العداد ${number}">
    <p>رقم الاشتراك <bdi>${number}</bdi></p></article>`));
  const html = `<!doctype html><html lang="ar" dir="rtl"><meta charset="utf-8">
  <title>ملصقات عدادات العرض</title><style>
    body{font:16px system-ui,sans-serif;color:#182928;margin:16px}
    main{display:grid;grid-template-columns:repeat(2,minmax(0,1fr));gap:12px}
    article{border:1px solid #9caeab;text-align:center;break-inside:avoid;padding:4px}
    img{width:42mm;height:42mm} h2,p{margin:4px} @page{size:A4;margin:10mm}
  </style><h1>ملصقات عدادات العرض</h1><main>${cards.join('')}</main></html>`;
  const created = [];
  let commitStarted = false;
  try {
    for (const account of accounts) {
      const {uid, email, password, name} = account;
      await auth.createUser({uid, email, password, displayName: name, emailVerified: true});
      created.push(uid);
    }
    commitStarted = true;
    await batch.commit();
  } catch (error) {
    // An ambiguous commit error can occur after Firestore persisted the batch.
    // Preserve accounts once commit has started so linked profiles never lose their logins.
    if (!commitStarted) await Promise.allSettled(created.map(uid => auth.deleteUser(uid)));
    else console.error(`Could not confirm Firestore commit for ${gid}; inspect that generator before retrying.`);
    throw error;
  }
  const htmlPath = join(output, `meters-${run}.html`);
  const credentialsPath = join(output, `logins-${run}.json`);
  const logins = accounts.map(({role, name, email, password, number}) => ({role, name, email, password, number}));
  writeFileSync(htmlPath, html, {mode: 0o600, flag: 'wx'});
  writeFileSync(credentialsPath, JSON.stringify({project, generatorId: gid, logins}, null, 2), {
    mode: 0o600, flag: 'wx',
  });
  console.table(logins);
  console.log(`Project: ${project}\nGenerator: ${gid}\nQR sheet: ${htmlPath}\nLogins: ${credentialsPath}`);
}

try {
  await seed();
} finally {
  await deleteApp(app);
}

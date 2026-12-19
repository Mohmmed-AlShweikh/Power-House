import {before,beforeEach,after,test} from 'node:test';
import assert from 'node:assert/strict';
import {readFileSync} from 'node:fs';
import {initializeTestEnvironment,assertFails,assertSucceeds} from '@firebase/rules-unit-testing';
import {doc,getDoc,setDoc,updateDoc,collection,getDocs,query,where,orderBy,limit,writeBatch,runTransaction,serverTimestamp} from 'firebase/firestore';
if(process.env.FIRESTORE_EMULATOR_HOST!=='127.0.0.1:8089')throw new Error('Local demo Firestore required');
let env;
const profile=(role,generatorId,status='approved',uid='test')=>({name:role,email:uid+'@example.test',credentialVersion:2,phone:'0591234567',idNumber:'',role,generatorId,status,subscriptionStatus:'active',ampereLimit:0,createdAt:1});
const generator=(ownerUid,status='approved')=>({name:'مولد',sector:'غزة',ownerUid,status,subscriptionStatus:'active',rejectionReason:'',createdAt:1,isOn:false,pricePerKwh:2});
const directory=g=>({name:g.name,sector:g.sector,status:g.status,subscriptionStatus:g.subscriptionStatus});
const db=(uid,verified=true)=>env.authenticatedContext(uid,{email:uid+'@example.test',email_verified:verified,auth_time:Math.floor(Date.now()/1000)}).firestore();
const pay=()=>({amountMinor:10000,date:Date.now(),reference:'test-reference',method:'cash',submittedAt:Date.now(),version:1});
const submission=(version=1)=>({payment:{...pay(),version},status:'pendingReview'});
const decision=(uid,status,reason='')=>({status,reviewedBy:uid,reviewedAt:Date.now(),reviewReason:reason,reviewedVersion:1});
before(async()=>{env=await initializeTestEnvironment({projectId:'demo-generator-portal',firestore:{host:'127.0.0.1',port:8089,rules:readFileSync(new URL('../../firestore.rules',import.meta.url),'utf8')}});});
after(async()=>{await env?.cleanup();});
beforeEach(async()=>{await env.clearFirestore();await env.withSecurityRulesDisabled(async context=>{
 const f=context.firestore();
 for(const [id,role,gid,status] of [['sa','super_admin',null,'approved'],['oa','generator_owner','a','approved'],['ob','generator_owner','b','approved'],['ca','user','a','approved'],['cb','user','b','approved'],['pending','user','a','pending']])await setDoc(doc(f,'users',id),profile(role,gid,status,id));
 for(const id of ['a','b']){const g=generator('o'+id);await setDoc(doc(f,'generators',id),g);await setDoc(doc(f,'generatorDirectory',id),directory(g));}
 for(const [id,userId,generatorId] of [['ba','ca','a'],['bb','cb','b'],['forged','ca','b']])await setDoc(doc(f,'bills',id),{userId,generatorId,status:'pending',amount:100,kwh:50});
 await setDoc(doc(f,'complaints','qa'),{userId:'ca',generatorId:'a',text:'اختبار',status:'open'});
});});
test('anonymous and unverified users cannot read data, even with a privileged profile',async()=>{
 await assertFails(getDoc(doc(env.unauthenticatedContext().firestore(),'users','ca')));
 for(const uid of ['ca','oa','sa']){await assertFails(getDoc(doc(db(uid,false),'users',uid)));await assertFails(getDocs(collection(db(uid,false),'generatorDirectory')));}
});
test('verified fresh account can pick approved active directory without a profile; no owner personal data',async()=>{
 const f=db('fresh');await assertSucceeds(getDocs(query(collection(f,'generatorDirectory'),where('status','==','approved'),where('subscriptionStatus','==','active'))));
 await assertFails(getDoc(doc(f,'users','oa')));await assertFails(getDocs(collection(f,'users')));
 assert.deepEqual(Object.keys((await getDoc(doc(db('ca'),'generatorDirectory','a'))).data()).sort(),['name','sector','status','subscriptionStatus']);
 await assertFails(updateDoc(doc(db('sa'),'generatorDirectory','a'),{phone:'contact'}));
});
test('pre-registration can list only public approved active generators',async()=>{
  await env.withSecurityRulesDisabled(async ctx=>{
    const f=ctx.firestore();
    await setDoc(doc(f,'generatorDirectory','closed'),{...directory(generator('oc')),subscriptionStatus:'inactive'});
    await setDoc(doc(f,'generatorDirectory','waiting'),directory(generator('ow','pending')));
  });
  for (const f of [env.unauthenticatedContext().firestore(),db('ca',false)]) {
    const dir=collection(f,'generatorDirectory');
    const matches=await assertSucceeds(getDocs(query(dir,where('status','==','approved'),where('subscriptionStatus','==','active'))));
    assert.deepEqual(matches.docs.map(d=>d.id).sort(),['a','b']);
    assert.deepEqual(Object.keys(matches.docs[0].data()).sort(),['name','sector','status','subscriptionStatus']);
    await assertFails(getDocs(dir));
    await assertFails(getDocs(query(dir,where('status','==','approved'))));
    await assertFails(getDoc(doc(f,'generatorDirectory','closed')));
    await assertFails(getDoc(doc(f,'generators','a')));
    await assertFails(getDocs(collection(f,'billingSubscribers')));
  }
});
test('owner registration is atomic pending pair, contact phone is required and never verified login identity',async()=>{
 const f=db('new'),u=profile('generator_owner','new-gen','pending','new'),g=generator('new','pending');
 await assertFails(setDoc(doc(f,'users','new'),u));const b=writeBatch(f);b.set(doc(f,'users','new'),u);b.set(doc(f,'generators','new-gen'),g);await assertSucceeds(b.commit());
 await assertFails(updateDoc(doc(f,'users','new'),{status:'approved'}));await assertFails(updateDoc(doc(f,'generators','new-gen'),{status:'approved'}));
});
test('consumer registration always pending, cannot join suspended or inactive generator',async()=>{
 const f=db('new');await assertSucceeds(setDoc(doc(f,'users','new'),{...profile('user','a','pending','new'),subscriptionStatus:'inactive'}));
 await assertFails(setDoc(doc(db('elevated'),'users','elevated'),profile('super_admin','a','approved','elevated')));
 await updateDoc(doc(db('sa'),'generators','b'),{status:'suspended',rejectionReason:'سبب الإيقاف'});
 await assertFails(setDoc(doc(db('blocked'),'users','blocked'),{...profile('user','b','pending','blocked'),subscriptionStatus:'inactive'}));
});
test('registration rejects unverified or mismatched email and synthetic identities',async()=>{
 await assertFails(setDoc(doc(db('new',false),'users','new'),{...profile('user','a','pending','new'),subscriptionStatus:'inactive'}));
 await assertFails(setDoc(doc(db('new'),'users','new'),{...profile('user','a','pending','other'),subscriptionStatus:'inactive'}));
 const fake=env.authenticatedContext('fake',{email:'123456789@powershare.app',email_verified:true}).firestore();await assertFails(getDocs(collection(fake,'generatorDirectory')));
});
test('self edits cannot approve, escalate, change generator or paid subscription',async()=>{
 const f=db('ca');for(const data of [{role:'super_admin'},{status:'suspended'},{generatorId:'b'},{subscriptionStatus:'inactive'}])await assertFails(updateDoc(doc(f,'users','ca'),data));
 await assertSucceeds(updateDoc(doc(f,'users','ca'),{name:'اسم',phone:'0591234567',idNumber:'123456789'}));
 await assertFails(getDocs(collection(f,'idIndex')));await assertFails(getDoc(doc(f,'idIndex','123456789')));
 for(const uid of ['ca','oa','sa'])await assertFails(updateDoc(doc(db(uid),'users','ca'),{password:'never-store'}));
});
test('owners read/approve only consumers from their generator, suspension/rejection require reason',async()=>{
 const f=db('oa');await assertSucceeds(getDocs(query(collection(f,'users'),where('generatorId','==','a'),where('role','in',['user','consumer']))));
 await assertFails(getDoc(doc(f,'users','cb')));await assertFails(updateDoc(doc(f,'users','cb'),{status:'approved'}));
 await assertFails(updateDoc(doc(f,'users','ca'),{status:'suspended',subscriptionStatus:'inactive'}));
 await assertSucceeds(updateDoc(doc(f,'users','ca'),{status:'suspended',subscriptionStatus:'inactive',rejectionReason:'سبب الإيقاف'}));
 await assertFails(getDoc(doc(db('ca'),'bills','ba')));await assertSucceeds(getDoc(doc(db('ca'),'users','ca')));
 await assertSucceeds(updateDoc(doc(f,'users','ca'),{status:'approved',subscriptionStatus:'active',rejectionReason:''}));
});
test('cross-generator bill and complaint reads are denied, own queries succeed',async()=>{
 const f=db('ca');await assertSucceeds(getDocs(query(collection(f,'bills'),where('generatorId','==','a'),where('userId','==','ca'))));
 for(const id of ['bb','forged'])await assertFails(getDoc(doc(f,'bills',id)));await assertFails(getDoc(doc(db('ob'),'complaints','qa')));
});
test('consumer records full payment but cannot approve it or submit for another user',async()=>{
 const f=db('ca');await assertSucceeds(updateDoc(doc(f,'bills','ba'),submission()));
 await assertFails(updateDoc(doc(f,'bills','ba'),decision('ca','paid')));await assertFails(updateDoc(doc(f,'bills','bb'),submission()));
 await assertFails(updateDoc(doc(f,'bills','ba'),submission()));
});
test('payment validation blocks images, wrong amounts, invalid method, future dates and oversized reference',async()=>{
 const f=db('ca');for(const change of [{amountMinor:10},{method:'gateway'},{date:Date.now()+172800000},{reference:'x'.repeat(81)}])await assertFails(updateDoc(doc(f,'bills','ba'),{status:'pendingReview',payment:{...pay(),...change}}));
 await assertFails(updateDoc(doc(f,'bills','ba'),{status:'pendingReview',receiptBase64:'image'}));await assertFails(updateDoc(doc(f,'bills','ba'),{...submission(),amount:1}));
});
test('owner approval is immutable and cannot be repeated or reversed after payment',async()=>{
 await updateDoc(doc(db('ca'),'bills','ba'),submission());const f=db('oa');await assertSucceeds(updateDoc(doc(f,'bills','ba'),decision('oa','paid')));
 await assertFails(updateDoc(doc(f,'bills','ba'),decision('oa','paid')));await assertFails(updateDoc(doc(f,'bills','ba'),decision('oa','rejected','late')));await assertFails(updateDoc(doc(db('ca'),'bills','ba'),submission()));
});
test('rejection requires reason; consumer can correct and resubmit; cross-tenant reviewer denied',async()=>{
 await updateDoc(doc(db('ca'),'bills','ba'),submission());await assertFails(updateDoc(doc(db('ob'),'bills','ba'),decision('ob','paid')));
 await assertFails(updateDoc(doc(db('oa'),'bills','ba'),decision('oa','rejected')));await assertSucceeds(updateDoc(doc(db('oa'),'bills','ba'),decision('oa','rejected','رقم غير صحيح')));
 await assertSucceeds(updateDoc(doc(db('ca'),'bills','ba'),submission(2)));await assertFails(updateDoc(doc(db('oa'),'bills','ba'),decision('oa','paid')));await assertSucceeds(updateDoc(doc(db('oa'),'bills','ba'),{...decision('oa','paid'),reviewedVersion:2}));
});
test('direct paid status without a submitted payment and forged reviewer are denied',async()=>{
 await assertFails(updateDoc(doc(db('oa'),'bills','ba'),decision('oa','paid')));await updateDoc(doc(db('ca'),'bills','ba'),submission());await assertFails(updateDoc(doc(db('oa'),'bills','ba'),decision('ob','paid')));
});
test('super-admin suspension blocks operational reads and directory projection follows private document',async()=>{
 const f=db('sa');const b=writeBatch(f);b.update(doc(f,'generators','a'),{status:'suspended',rejectionReason:'سبب'});b.update(doc(f,'generatorDirectory','a'),{status:'suspended'});await assertSucceeds(b.commit());
 await assertFails(getDoc(doc(db('oa'),'bills','ba')));await assertFails(getDoc(doc(db('ca'),'bills','ba')));await assertSucceeds(getDoc(doc(db('ca'),'generators','a')));
});

test('concurrent owner reviews commit one decision and one feedback record',async()=>{
 await updateDoc(doc(db('ca'),'bills','ba'),submission());
 async function approve(){const f=db('oa');return runTransaction(f,async tx=>{
  const ref=doc(f,'bills','ba'),snapshot=await tx.get(ref);
  if(snapshot.data().status==='paid')return false;
  tx.update(ref,decision('oa','paid'));
  tx.set(doc(f,'alerts','race-ba-v1'),{generatorId:'a',userId:'ca',title:'تم اعتماد الدفع',body:'اختبار',type:'paymentApproved',read:false,createdAt:Date.now()});
  return true;
 });}
 const results=await Promise.allSettled([approve(),approve()]);
 assert.equal(results.filter(r=>r.status==='fulfilled'&&r.value===true).length,1);
 for(const result of results){if(result.status==='rejected')assert.equal(result.reason.code,'permission-denied');}
 // A late commit can be denied by the immutable paid-state rule instead of
 // being retried as ABORTED; either outcome must leave exactly one approval.
 assert.equal((await getDoc(doc(db('ca'),'bills','ba'))).data().status,'paid');
 const feedback=await getDocs(query(collection(db('ca'),'alerts'),where('generatorId','==','a'),where('userId','==','ca')));assert.equal(feedback.size,1);
});
test('billing settings owner only, validated integer money, cross-tenant denied',async()=>{
 const settings={generatorId:'a',priceAgorot:2800,minimumUnitsMilli:1500,cycleDays:10,roundingThresholdAgorot:50,unitName:'وحدة',updatedBy:'oa',updatedAt:serverTimestamp()};
 await assertSucceeds(setDoc(doc(db('oa'),'billingSettings','a'),settings));
 await assertSucceeds(getDoc(doc(db('oa'),'billingSettings','a')));
 await assertSucceeds(getDoc(doc(db('ca'),'billingSettings','a')));
 for(const uid of ['ca','ob','pending','sa']){if(uid!=='ca')await assertFails(getDoc(doc(db(uid),'billingSettings','a')));await assertFails(setDoc(doc(db(uid),'billingSettings','a'),settings));}
 await assertFails(updateDoc(doc(db('oa'),'billingSettings','a'),{priceAgorot:1.5,updatedAt:serverTimestamp()}));
 await assertFails(updateDoc(doc(db('oa'),'billingSettings','a'),{roundingThresholdAgorot:0,updatedAt:serverTimestamp()}));
 await assertFails(updateDoc(doc(db('oa'),'billingSettings','a'),{unitName:'',updatedAt:serverTimestamp()}));
});
test('new invoice snapshot is retained and cannot be edited by payment actors',async()=>{
 const f=db('oa'),snapshot={amountAgorot:28000,denominator:1000,rawNumerator:28000000,minimumNumerator:4200000,settings:{priceAgorot:2800,minimumUnitsMilli:1500,roundingThresholdAgorot:50,unitName:'وحدة'}};
 const bill={userId:'ca',generatorId:'a',status:'pending',amount:280,kwh:10,month:'نوفمبر',year:2026,createdAt:Date.now(),amountAgorot:28000,billingSnapshot:snapshot};
 await assertSucceeds(setDoc(doc(f,'bills','frozen'),bill));
 await assertFails(setDoc(doc(f,'bills','mismatch'),{...bill,amountAgorot:1}));
 await assertFails(updateDoc(doc(f,'bills','frozen'),{'billingSnapshot.settings.priceAgorot':1}));
 await assertFails(updateDoc(doc(db('ca'),'bills','frozen'),{billingSnapshot:{...snapshot,amountAgorot:1}}));
 await assertFails(getDoc(doc(db('cb'),'bills','frozen')));
});
async function seedReader(){await env.withSecurityRulesDisabled(async c=>{const f=c.firestore();await setDoc(doc(f,'users','ra'),profile('meter_reader','a','approved','ra'));await setDoc(doc(f,'meterStaff','ra'),{name:'عامل',generatorId:'a',active:true,inviteCode:'code'});await setDoc(doc(f,'readerRounds','a'),{generatorId:'a',roundId:'round',status:'open',date:1,cycleDays:10});await setDoc(doc(f,'meterAssignments','round_ca'),{generatorId:'a',readerUid:'ra',roundId:'round',name:'مشترك',address:'حي',number:'1',previousMilli:20000,averageMilli:1000});});}
test('meter invite consumed atomically once, forged self-approval and expired invite denied',async()=>{
 const code='a'.repeat(32),f=db('oa');await assertSucceeds(setDoc(doc(f,'meterInvites',code),{generatorId:'a',createdBy:'oa',createdAt:serverTimestamp(),expiresAt:0,revoked:false,usedBy:''}));
 const r=db('newreader'),user={...profile('meter_reader','a','approved','newreader'),inviteCode:code};await assertFails(setDoc(doc(r,'users','newreader'),user));
 const b=writeBatch(r);b.set(doc(r,'users','newreader'),user);b.set(doc(r,'meterStaff','newreader'),{name:'meter_reader',generatorId:'a',active:true,inviteCode:code});b.update(doc(r,'meterInvites',code),{usedBy:'newreader'});await assertSucceeds(b.commit());
 await assertFails(updateDoc(doc(db('other'),'meterInvites',code),{usedBy:'other'}));await assertFails(getDocs(collection(r,'meterInvites')));
 await assertFails(setDoc(doc(db('ob'),'meterInvites','b'.repeat(32)),{generatorId:'a',createdBy:'ob',createdAt:serverTimestamp(),expiresAt:0,revoked:false,usedBy:''}));
});
test('reader cannot see prices, money, past rounds or other generator; current row writes only',async()=>{
 await seedReader();const r=db('ra');await assertSucceeds(getDoc(doc(r,'meterAssignments','round_ca')));for(const [col,id] of [['bills','ba'],['billingSettings','a'],['generators','a'],['complaints','qa'],['users','ca']])await assertFails(getDoc(doc(r,col,id)));
 const value={generatorId:'a',roundId:'round',subscriberId:'ca',readerUid:'ra',currentMilli:21000,previousMilli:20000,confirmedJump:false,updatedBy:'ra',updatedAt:serverTimestamp()};
 await assertSucceeds(setDoc(doc(r,'meterReadings','round_ca'),value));await assertFails(updateDoc(doc(r,'meterReadings','round_ca'),{currentMilli:19000,updatedAt:serverTimestamp()}));await assertFails(updateDoc(doc(r,'meterReadings','round_ca'),{priceAgorot:1,updatedAt:serverTimestamp()}));
 await assertFails(updateDoc(doc(r,'meterReadings','round_ca'),{currentMilli:24000,updatedAt:serverTimestamp()}));await assertSucceeds(updateDoc(doc(r,'meterReadings','round_ca'),{currentMilli:24000,confirmedJump:true,updatedAt:serverTimestamp()}));
 await assertFails(getDoc(doc(db('cb'),'meterReadings','round_ca')));await assertFails(getDoc(doc(db('ob'),'meterReadings','round_ca')));
 await updateDoc(doc(db('oa'),'readerRounds','a'),{status:'closed'});await assertFails(getDoc(doc(r,'meterReadings','round_ca')));await assertFails(setDoc(doc(r,'meterReadings','round_ca'),value));
});
test('owner revocation immediately blocks reader and cannot be self-reversed',async()=>{await seedReader();const f=db('oa'),b=writeBatch(f);b.update(doc(f,'meterStaff','ra'),{active:false});b.update(doc(f,'users','ra'),{status:'suspended',rejectionReason:'إلغاء الصلاحية'});await assertSucceeds(b.commit());await assertFails(getDoc(doc(db('ra'),'readerRounds','a')));await assertFails(updateDoc(doc(db('ra'),'meterStaff','ra'),{active:true}));});
test('only the responsible owner can atomically restore a revoked meter reader',async()=>{
 await seedReader();
 const r=db('ra'),a=db('oa'),other=db('ob');
 const change=(f,active)=>{const b=writeBatch(f);b.update(doc(f,'meterStaff','ra'),{active});b.update(doc(f,'users','ra'),{status:active?'approved':'suspended',rejectionReason:active?'':'إلغاء الصلاحية'});return b.commit();};
 await assertSucceeds(change(a,false));
 await assertFails(change(r,true));await assertFails(change(other,true));
 await assertFails(updateDoc(doc(a,'meterStaff','ra'),{active:true}));
 await assertSucceeds(change(a,true));
 await assertSucceeds(getDoc(doc(r,'readerRounds','a')));
});
test('active reader contact changes and atomic rename keep the staff label in sync',async()=>{
 await seedReader();
 const f=db('ra'), user=doc(f,'users','ra'), staff=doc(f,'meterStaff','ra');
 await assertSucceeds(updateDoc(user,{name:'meter_reader',address:'غزة',phone:'0599636363',idNumber:'123123123'}));
 await assertFails(updateDoc(staff,{name:'اسم عشوائي'}));
 const b=writeBatch(f);
 b.update(user,{name:'عامل جديد',address:'غزة',phone:'0599636363',idNumber:'123123123'});
 b.update(staff,{name:'عامل جديد'});
 await assertSucceeds(b.commit());
 assert.equal((await getDoc(staff)).data().name,'عامل جديد');
 await assertFails(updateDoc(user,{generatorId:'b'}));
});
test('between-round catalog is scoped to the current reader; no private account document',async()=>{
 await seedReader();
 await env.withSecurityRulesDisabled(async c=>{
  const f=c.firestore();await updateDoc(doc(f,'readerRounds','a'),{status:'closed'});
  for(const [id,readerUid] of [['own','ra'],['other','rb']]){
   await setDoc(doc(f,'readerSubscriberViews',id),{generatorId:'a',readerUid,name:id,number:'001',previousMilli:2000});
   await setDoc(doc(f,'billingSubscribers',id),{generatorId:'a',readerUid,phone:'0590000000'});
  }
 });
 const r=db('ra');
 const visible=await assertSucceeds(getDocs(query(collection(r,'readerSubscriberViews'),where('generatorId','==','a'),where('readerUid','==','ra'))));
 assert.deepEqual(visible.docs.map(d=>d.id),['own']);
 await assertFails(getDoc(doc(r,'readerSubscriberViews','other')));
 await assertFails(getDoc(doc(r,'billingSubscribers','own')));
 await assertFails(updateDoc(doc(r,'readerSubscriberViews','own'),{previousMilli:9000}));
});

const cycleData=()=>({generatorId:'a',roundId:'round',subscriberId:'ca',userId:'ca',name:'مشترك',date:Date.now(),snapshot:{amountAgorot:10000},amountAgorot:10000,paidAgorot:0,paymentSequence:0,pendingPaymentId:'',published:false,status:'unpaid',revision:0});
async function seedCycle(){await seedReader();await env.withSecurityRulesDisabled(async c=>{const f=c.firestore();await setDoc(doc(f,'cycleBills','round_ca'),cycleData());await setDoc(doc(f,'accountBalances','ca'),{generatorId:'a',subscriberId:'ca',userId:'ca',billedAgorot:10000,collectedAgorot:0});await setDoc(doc(f,'billingSubscribers','ca'),{generatorId:'a',userId:'ca',name:'مشترك',phone:'',address:'حي',number:'1',previousMilli:20000,averageMilli:1000,recentDifferences:[1000],readerUid:'ra',active:true,lastRoundId:''});});}
test('closed-round history returns only the reader’s own recorded readings',async()=>{
 await seedReader();
 await env.withSecurityRulesDisabled(async c=>{
  const f=c.firestore();await updateDoc(doc(f,'readerRounds','a'),{status:'closed'});
  for(const [id,readerUid,updatedBy] of [['mine','ra','ra'],['owner','ra','oa'],['other','rb','rb']]){
   await setDoc(doc(f,'meterReadings',id),{generatorId:'a',roundId:'round',readerUid,updatedBy,previousMilli:1000,currentMilli:2000,updatedAt:serverTimestamp()});
  }
 });
 const r=db('ra');
 const scoped=query(collection(r,'meterReadings'),where('generatorId','==','a'),where('readerUid','==','ra'),where('updatedBy','==','ra'));
 const latest=await assertSucceeds(getDocs(query(scoped,orderBy('updatedAt','desc'),limit(1))));
 const visible=await assertSucceeds(getDocs(query(scoped,where('roundId','==','round'))));
 assert.deepEqual(latest.docs.map(d=>d.id),['mine']);
 assert.deepEqual(visible.docs.map(d=>d.id),['mine']);
 await assertFails(getDocs(query(collection(r,'meterReadings'),where('generatorId','==','a'),where('readerUid','==','ra'))));
});
test('new round collections owner only and isolated; no reader money or past/private subscriber data',async()=>{await seedCycle();const f=db('oa');const round={generatorId:'a',status:'open',date:Date.now(),cycleDays:10,settings:{priceAgorot:100},subscriberIds:['ca'],createdBy:'oa'};await assertSucceeds(setDoc(doc(f,'billingRounds','round'),round));await assertSucceeds(setDoc(doc(f,'billingLinks','ca'),{generatorId:'a',subscriberId:'ca'}));await assertSucceeds(setDoc(doc(f,'readingCorrections','x'),{generatorId:'a',billId:'round_ca',before:{},after:{},reason:'تصحيح',by:'oa',at:serverTimestamp()}));for(const [col,id]of [['billingRounds','round'],['billingSubscribers','ca'],['readingCorrections','x'],['accountBalances','ca'],['cycleBills','round_ca']]){await assertSucceeds(getDoc(doc(f,col,id)));for(const uid of ['ra','ob','cb']){await assertFails(getDoc(doc(db(uid),col,id)));await assertFails(setDoc(doc(db(uid),col,id),{...round}));}}await assertSucceeds(getDoc(doc(db('ca'),'accountBalances','ca')));await assertFails(getDoc(doc(db('ca'),'cycleBills','round_ca')));await assertFails(updateDoc(doc(db('ca'),'accountBalances','ca'),{collectedAgorot:10000}));await assertFails(updateDoc(doc(f,'readingCorrections','x'),{reason:'إخفاء'}));});
test('partial payment atomic submission and immutable approval cannot duplicate or exceed balance',async()=>{
 await seedCycle();const owner=db('oa'),c=db('ca');await updateDoc(doc(owner,'cycleBills','round_ca'),{published:true});await assertSucceeds(getDoc(doc(c,'cycleBills','round_ca')));
 const payment={generatorId:'a',billId:'round_ca',subscriberId:'ca',userId:'ca',roundId:'round',amountAgorot:4000,date:Date.now(),reference:'R1',method:'cash',status:'pending',sequence:1,submittedAt:serverTimestamp()};
 await assertFails(setDoc(doc(c,'cyclePayments','round_ca_1'),payment));let b=writeBatch(c);b.set(doc(c,'cyclePayments','round_ca_1'),payment);b.update(doc(c,'cycleBills','round_ca'),{pendingPaymentId:'round_ca_1',paymentSequence:1});await assertSucceeds(b.commit());await assertFails(updateDoc(doc(c,'cyclePayments','round_ca_1'),{status:'approved'}));
 b=writeBatch(owner);b.update(doc(owner,'cyclePayments','round_ca_1'),{status:'approved',reason:'',reviewedBy:'oa',reviewedAt:serverTimestamp()});b.update(doc(owner,'cycleBills','round_ca'),{paidAgorot:4000,pendingPaymentId:'',status:'partial'});b.update(doc(owner,'accountBalances','ca'),{collectedAgorot:4000});await assertSucceeds(b.commit());
 await assertFails(updateDoc(doc(owner,'cyclePayments','round_ca_1'),{status:'approved',reviewedAt:serverTimestamp()}));
 b=writeBatch(c);b.set(doc(c,'cyclePayments','round_ca_2'),{...payment,sequence:2,amountAgorot:6001});b.update(doc(c,'cycleBills','round_ca'),{pendingPaymentId:'round_ca_2',paymentSequence:2});await assertFails(b.commit());
 for(const uid of ['ra','cb','ob']){await assertFails(getDoc(doc(db(uid),'cyclePayments','round_ca_1')));await assertFails(setDoc(doc(db(uid),'cyclePayments','attack'),payment));}
});
test('a linked consumer watches a newly saved reading before billing, only while ownership remains valid', async () => {
  await seedReader();
  const {onSnapshot}=await import('firebase/firestore');
  const gid='a', sid='ca', bid='round_ca';
  const reading=(f)=>doc(f,'meterReadings',bid);
  const scoped=(f,g=gid,s=sid)=>query(collection(f,'meterReadings'),
    where('generatorId','==',g),where('subscriberId','==',s));
  const admin=async (change)=>env.withSecurityRulesDisabled(c=>change(c.firestore()));
  await admin(async f=>{
    await setDoc(doc(f,'billingLinks','ca'),{generatorId:gid,subscriberId:sid,activationKey:'claimed'});
    await setDoc(doc(f,'billingSubscribers',sid),{generatorId:gid,userId:'ca',active:true,activationKey:'claimed'});
  });
  const c=db('ca');
  const watcher=(q,predicate)=>{
    let stop;
    const received=new Promise((resolve,reject)=>{
      stop=onSnapshot(q,s=>{if(predicate(s))resolve(s);},reject);
    });
    return [received,()=>stop?.()];
  };
  // The exact production query works during an open round before any bill exists.
  const [initial,stopInitial]=watcher(scoped(c),s=>s.empty);
  try { await initial; } finally {stopInitial();}
  const [next,stopNext]=watcher(scoped(c),s=>!s.empty);
  try {
    const r=db('ra');
    await assertSucceeds(setDoc(reading(r),{
      generatorId:gid,roundId:'round',subscriberId:sid,readerUid:'ra',
      currentMilli:21000,previousMilli:20000,confirmedJump:false,
      updatedBy:'ra',updatedAt:serverTimestamp(),
    }));
    assert.equal((await next).docs[0].data().currentMilli,21000);
  } finally {stopNext();}
  await assertSucceeds(getDoc(reading(c)));
  await assertFails(getDoc(reading(db('cb'))));
  await assertFails(getDoc(reading(db('ca',false))));
  await assertFails(getDocs(query(collection(c,'meterReadings'),where('generatorId','==',gid))));
  await assertFails(getDocs(scoped(c,'b')));
  await assertFails(getDocs(scoped(c,gid,'not-mine')));
  await assertFails(updateDoc(reading(c),{currentMilli:22000}));
  await admin(f=>updateDoc(doc(f,'billingSubscribers',sid),{active:false}));
  await assertFails(getDoc(reading(c)));
  await assertFails(getDocs(scoped(c)));
  await admin(f=>updateDoc(doc(f,'billingSubscribers',sid),{active:true,userId:'somebody-else'}));
  await assertFails(getDoc(reading(c)));
  await assertFails(getDocs(scoped(c)));
  await admin(f=>updateDoc(doc(f,'billingSubscribers',sid),{userId:'ca',activationKey:'different'}));
  await assertFails(getDoc(reading(c)));
  await assertFails(getDocs(scoped(c)));
});

test('offline reader write queues one row and reconciles after reconnect',async()=>{await seedReader();const r=db('ra');await getDoc(doc(r,'meterAssignments','round_ca'));await getDoc(doc(r,'readerRounds','a'));await getDoc(doc(r,'users','ra'));const {disableNetwork,enableNetwork,getDocFromCache}=await import('firebase/firestore');await disableNetwork(r);const pending=setDoc(doc(r,'meterReadings','round_ca'),{generatorId:'a',roundId:'round',subscriberId:'ca',readerUid:'ra',currentMilli:21000,previousMilli:20000,confirmedJump:false,updatedBy:'ra',updatedAt:serverTimestamp()});await new Promise(resolve=>setTimeout(resolve,20));assert.equal((await getDocFromCache(doc(r,'meterReadings','round_ca'))).metadata.hasPendingWrites,true);await enableNetwork(r);await assertSucceeds(pending);assert.equal((await getDoc(doc(r,'meterReadings','round_ca'))).data().currentMilli,21000);});
test('finance summaries, control and expense history owner-only; cross-tenant and reader denied',async()=>{
 await seedCycle();const f=db('oa'),summary={generatorId:'a',generation:'x',kind:'total',key:'all',billedAgorot:10000,collectedAgorot:0,outstandingAgorot:10000,costAgorot:0,fuelAgorot:0,maintenanceAgorot:0,wagesAgorot:0,equipmentAgorot:0,otherAgorot:0};
 await assertSucceeds(setDoc(doc(f,'financeControl','a'),{generatorId:'a',generation:'x',locked:false,token:'x',startedAt:1}));await assertSucceeds(setDoc(doc(f,'financeSummaries','a_x_total_all'),summary));const expense={generatorId:'a',amountAgorot:100,date:Date.now(),roundId:'round',category:'fuel',note:'وقود',deleted:false,createdBy:'oa',createdAt:serverTimestamp(),updatedBy:'oa',updatedAt:serverTimestamp()};await assertSucceeds(setDoc(doc(f,'expenses','e'),expense));await assertSucceeds(setDoc(doc(f,'expenseChanges','h'),{generatorId:'a',expenseId:'e',before:null,after:expense,by:'oa',at:serverTimestamp()}));
 for(const uid of ['ca','cb','ob','ra'])for(const [col,id,data]of [['financeControl','a',{generatorId:'a',generation:'x',locked:false,token:'x',startedAt:1}],['financeSummaries','a_x_total_all',summary],['expenses','e',expense],['expenseChanges','h',{generatorId:'a',expenseId:'e',by:uid,at:serverTimestamp()}]]){await assertFails(getDoc(doc(db(uid),col,id)));await assertFails(setDoc(doc(db(uid),col,id),data));}
 await assertFails(updateDoc(doc(f,'expenses','e'),{amountAgorot:1.5,updatedAt:serverTimestamp()}));await assertFails(updateDoc(doc(f,'expenseChanges','h'),{by:'other'}));
 await updateDoc(doc(f,'financeControl','a'),{locked:true});await assertFails(updateDoc(doc(f,'expenses','e'),{amountAgorot:200,updatedAt:serverTimestamp()}));await assertFails(updateDoc(doc(f,'cycleBills','round_ca'),{amountAgorot:20000}));
});
test('approved cycle payment reversal requires reason and matching bill balance once',async()=>{await seedCycle();await env.withSecurityRulesDisabled(async c=>{await updateDoc(doc(c.firestore(),'cycleBills','round_ca'),{paidAgorot:4000,status:'partial'});await setDoc(doc(c.firestore(),'cyclePayments','p'),{generatorId:'a',billId:'round_ca',userId:'ca',subscriberId:'ca',roundId:'round',amountAgorot:4000,status:'approved'});});const f=db('oa'),b=writeBatch(f);b.update(doc(f,'cyclePayments','p'),{status:'reversed',reversalReason:'تصحيح',reversedBy:'oa',reversedAt:serverTimestamp()});b.update(doc(f,'cycleBills','round_ca'),{paidAgorot:0,status:'unpaid'});await assertSucceeds(b.commit());await assertFails(updateDoc(doc(f,'cyclePayments','p'),{status:'reversed',reversedAt:serverTimestamp()}));});
test('publication and share markers are owner-only; linked bill and alert publish atomically',async()=>{await seedCycle();const f=db('oa');const b=writeBatch(f);b.update(doc(f,'cycleBills','round_ca'),{published:true,publicationRecipient:'ca'});b.set(doc(f,'alerts','cycle_round_ca'),{generatorId:'a',userId:'ca',title:'فاتورة جديدة',body:'راجع الكشف',type:'newBill',read:false,createdAt:Date.now()});await assertSucceeds(b.commit());await assertSucceeds(getDoc(doc(db('ca'),'cycleBills','round_ca')));await assertSucceeds(getDoc(doc(db('ca'),'alerts','cycle_round_ca')));const marker={generatorId:'a',billId:'round_ca',roundId:'round',status:'marked',by:'oa',at:serverTimestamp()};await assertSucceeds(setDoc(doc(f,'billShares','round_ca'),marker));for(const uid of ['ra','ca','cb','ob']){await assertFails(getDoc(doc(db(uid),'billShares','round_ca')));await assertFails(setDoc(doc(db(uid),'billShares','round_ca'),marker));await assertFails(updateDoc(doc(db(uid),'cycleBills','round_ca'),{published:false}));}});
test('expired and revoked invitations never create a reader; unauthenticated codes are private',async()=>{for(const variant of ['expired','revoked']){const code=(variant=='expired'?'c':'d').repeat(32);await env.withSecurityRulesDisabled(async c=>setDoc(doc(c.firestore(),'meterInvites',code),{generatorId:'a',createdBy:'oa',createdAt:serverTimestamp(),expiresAt:variant=='expired'?1:0,revoked:variant=='revoked',usedBy:''}));const f=db('fresh'),b=writeBatch(f);b.set(doc(f,'users','fresh'),{...profile('meter_reader','a','approved','fresh'),inviteCode:code});b.set(doc(f,'meterStaff','fresh'),{name:'meter_reader',generatorId:'a',active:true,inviteCode:code});b.update(doc(f,'meterInvites',code),{usedBy:'fresh'});await assertFails(b.commit());await assertFails(getDoc(doc(env.unauthenticatedContext().firestore(),'meterInvites',code)));}});
test('summary updates remain exact under concurrent transactions',async()=>{const f=db('oa'),ref=doc(f,'financeSummaries','a_x_total_all');await setDoc(ref,{generatorId:'a',generation:'x',kind:'total',key:'all',billedAgorot:10000,collectedAgorot:0,outstandingAgorot:10000,costAgorot:0,fuelAgorot:0,maintenanceAgorot:0,wagesAgorot:0,equipmentAgorot:0,otherAgorot:0});async function increment(){await runTransaction(f,async tx=>{const d=(await tx.get(ref)).data();tx.update(ref,{collectedAgorot:d.collectedAgorot+100,outstandingAgorot:d.outstandingAgorot-100});});}await Promise.all([increment(),increment()]);assert.equal((await getDoc(ref)).data().collectedAgorot,200);assert.equal((await getDoc(ref)).data().outstandingAgorot,9800);});
test('manual account linking can repair payment ownership without altering amounts',async()=>{await seedCycle();await env.withSecurityRulesDisabled(async c=>{await setDoc(doc(c.firestore(),'cyclePayments','manual'),{generatorId:'a',billId:'round_ca',userId:'',status:'approved',amountAgorot:1000});});const f=db('oa');await assertSucceeds(updateDoc(doc(f,'cyclePayments','manual'),{userId:'ca'}));await assertSucceeds(getDoc(doc(db('ca'),'cyclePayments','manual')));await assertFails(updateDoc(doc(f,'cyclePayments','manual'),{userId:'cb'}));await assertFails(updateDoc(doc(db('ca'),'cyclePayments','manual'),{amountAgorot:1}));});
test('own plain contacts editable for consumers owners readers without credential escalation',async()=>{await seedReader();for(const uid of ['ca','oa','ra']){const f=db(uid);await assertSucceeds(updateDoc(doc(f,'users',uid),{phone:'0561234567',idNumber:'123456789',address:'عنوان جديد'}));for(const data of [{role:'super_admin'},{status:'approved',generatorId:'b'},{subscriptionStatus:'inactive'},{credentialVersion:3},{email:'other@example.test'},{phone:'123'},{idNumber:'abc'}])await assertFails(updateDoc(doc(f,'users',uid),data));}await assertFails(updateDoc(doc(db('cb'),'users','ca'),{phone:'0591234567'}));});
test('owner and consumer enrollment require mobile; legacy missing contact remains editable',async()=>{const f=db('new');await assertFails(setDoc(doc(f,'users','new'),{...profile('user','a','pending','new'),phone:'',subscriptionStatus:'inactive'}));await assertFails(setDoc(doc(f,'users','new'),{...profile('user','a','pending','new'),phone:'123',subscriptionStatus:'inactive'}));await env.withSecurityRulesDisabled(c=>updateDoc(doc(c.firestore(),'users','ca'),{phone:''}));await assertSucceeds(updateDoc(doc(db('ca'),'users','ca'),{address:'بلا إغلاق الحساب'}));});
test('legacy international mobile does not block an owner approving the subscriber',async()=>{await env.withSecurityRulesDisabled(c=>updateDoc(doc(c.firestore(),'users','pending'),{phone:'+970591234567'}));await assertSucceeds(updateDoc(doc(db('oa'),'users','pending'),{status:'approved',subscriptionStatus:'active'}));});
test('preparation can read missing assignment then create it; cancel only preparing atomically',async()=>{const f=db('oa');await assertSucceeds(getDoc(doc(f,'meterAssignments','resume_ca')));const round={generatorId:'a',status:'preparing',date:1,cycleDays:10,settings:{},subscriberIds:['ca'],createdBy:'oa'};await setDoc(doc(f,'billingRounds','resume'),round);await setDoc(doc(f,'readerRounds','a'),{generatorId:'a',roundId:'resume',status:'preparing',date:1,cycleDays:10});await assertSucceeds(setDoc(doc(f,'meterAssignments','resume_ca'),{generatorId:'a',readerUid:'oa',roundId:'resume',name:'اسم',address:'حي',number:'1',previousMilli:0,averageMilli:0}));await assertFails(getDoc(doc(db('ob'),'meterAssignments','resume_ca')));await assertFails(updateDoc(doc(f,'readerRounds','a'),{status:'cancelled'}));const b=writeBatch(f);b.update(doc(f,'billingRounds','resume'),{status:'cancelled'});b.update(doc(f,'readerRounds','a'),{status:'cancelled'});await assertSucceeds(b.commit());await assertFails(updateDoc(doc(db('ca'),'billingRounds','resume'),{status:'open'}));});

test('bulk subscriber QR is stable and reader receives only the assigned total', async () => {
  await seedCycle();
  const owner = db('oa');
  const reader = db('ra');
  const subscriber = doc(owner, 'billingSubscribers', 'import-test');
  const imported = {
    generatorId: 'a', name: 'مشترك', phone: '0591234567', address: '',
    number: '001', previousMilli: 20000, averageMilli: 0,
    recentDifferences: [], readerUid: 'ra', userId: '', active: true,
    lastRoundId: '', linkPending: false,
    qrCode: 'generator-portal:meter:v1:import-test'
  };
  await assertSucceeds(setDoc(subscriber, imported));
  await assertFails(updateDoc(subscriber, {qrCode: 'different'}));
  await assertFails(setDoc(doc(reader, 'billingSubscribers', 'import-test'), imported));
  await assertFails(setDoc(doc(db('ob'), 'billingSubscribers', 'import-test'), imported));

  const assignment = doc(owner, 'meterAssignments', 'round_ca');
  await assertSucceeds(updateDoc(assignment, {outstandingAgorot: 10000}));
  await assertFails(updateDoc(assignment, {outstandingAgorot: -1}));
  await assertFails(updateDoc(assignment, {collectedAgorot: 20}));
  assert.equal((await assertSucceeds(getDoc(
    doc(reader, 'meterAssignments', 'round_ca')))).data().outstandingAgorot, 10000);
  await assertFails(getDoc(doc(reader, 'accountBalances', 'ca')));
  await assertFails(getDoc(doc(db('ob'), 'meterAssignments', 'round_ca')));
  await assertFails(updateDoc(doc(reader, 'meterAssignments', 'round_ca'),
    {outstandingAgorot: 0}));
});

test('owner can record one in-app completion for their round and other tenants cannot read it', async () => {
  await seedReader();
  const owner = db('oa');
  const round = doc(owner, 'billingRounds', 'ready');
  await setDoc(round, {
    generatorId: 'a', status: 'open', date: Date.now(), cycleDays: 10,
    settings: {}, subscriberIds: ['ca'], createdBy: 'oa'
  });
  const alert = {
    generatorId: 'a', userId: 'oa', title: 'اكتملت قراءة العدادات',
    body: 'تمت المزامنة', type: 'roundReadingsComplete',
    read: false, createdAt: Date.now()
  };
  const batch = writeBatch(owner);
  batch.update(round, {readyNotified: true});
  batch.set(doc(owner, 'alerts', 'round_ready_ready'), alert);
  await assertSucceeds(batch.commit());
  await assertFails(updateDoc(round, {readyNotified: false}));
  await assertSucceeds(getDoc(doc(owner, 'alerts', 'round_ready_ready')));
  await assertFails(getDoc(doc(db('ra'), 'alerts', 'round_ready_ready')));
  await assertFails(getDoc(doc(db('ob'), 'alerts', 'round_ready_ready')));
});

test('verified owner activates their generator atomically and consumer joins immediately', async () => {
 const f = db('freshOwner'), id = 'public-generator';
 const u = profile('generator_owner', id, 'approved', 'freshOwner');
 const g = generator('freshOwner');
 const write = (client, includeDirectory, projection = directory(g)) => {
  const batch = writeBatch(client);
  batch.set(doc(client, 'users', 'freshOwner'), u);
  batch.set(doc(client, 'generators', id), g);
  if (includeDirectory) batch.set(doc(client, 'generatorDirectory', id), projection);
  return batch.commit();
 };
 await assertFails(write(f, false));
 await assertFails(write(db('freshOwner', false), true));
 await assertFails(write(f, true, {...directory(g), ownerUid: 'freshOwner'}));
 await assertSucceeds(write(f, true));
 const c = db('freshConsumer');
 await assertSucceeds(getDoc(doc(c, 'generatorDirectory', id)));
 await assertSucceeds(setDoc(doc(c, 'users', 'freshConsumer'),
     profile('user', id, 'approved', 'freshConsumer')));
 const owner = db('sa'), pause = writeBatch(owner);
 pause.update(doc(owner, 'generators', id), {subscriptionStatus: 'inactive'});
 pause.update(doc(owner, 'generatorDirectory', id), {subscriptionStatus: 'inactive'});
 await assertSucceeds(pause.commit());
 await assertFails(updateDoc(doc(f, 'generators', id), {subscriptionStatus: 'active'}));
 await assertFails(updateDoc(doc(f, 'generatorDirectory', id), {subscriptionStatus: 'active'}));
 await assertFails(setDoc(doc(db('late'), 'users', 'late'), profile('user', id, 'approved', 'late')));
 const resume = writeBatch(owner);
 resume.update(doc(owner, 'generators', id), {subscriptionStatus: 'active'});
 resume.update(doc(owner, 'generatorDirectory', id), {subscriptionStatus: 'active'});
 await assertSucceeds(resume.commit());
 await assertSucceeds(setDoc(doc(db('late'), 'users', 'late'), profile('user', id, 'approved', 'late')));
});

test('daily schedule is readable by the tenant and writable only by its owner', async () => {
 const own = doc(db('oa'), 'generators', 'a');
 await assertSucceeds(updateDoc(own, {operatingHours: 3}));
 assert.equal((await assertSucceeds(getDoc(doc(db('ca'), 'generators', 'a')))).data().operatingHours, 3);
 await assertFails(updateDoc(doc(db('ca'), 'generators', 'a'), {operatingHours: 5}));
 await assertFails(updateDoc(doc(db('ob'), 'generators', 'a'), {operatingHours: 5}));
 await assertFails(getDoc(doc(db('cb'), 'generators', 'a')));
 for (const operatingHours of [32768, 65536, 131071]) {
  await assertSucceeds(updateDoc(own, {operatingHours}));
 }
 for (const operatingHours of [131072, -1, 1.5, '3']) {
  await assertFails(updateDoc(own, {operatingHours}));
 }
 await assertSucceeds(updateDoc(own, {operatingHours: 0}));
});

test('linked subscriber can query only their own meter readings and cannot write them', async () => {
  await env.withSecurityRulesDisabled(async ctx => {
    const demo = ctx.firestore();
    await setDoc(doc(demo, 'billingLinks', 'ca'), {generatorId: 'a', subscriberId: 'one'});
    await setDoc(doc(demo, 'billingSubscribers', 'one'), {generatorId: 'a', userId: 'ca', active: true});
    for (const [id, generatorId, subscriberId] of [['own','a','one'], ['other','a','two'], ['cross','b','one']]) {
      await setDoc(doc(demo, 'meterReadings', id), {generatorId, subscriberId, currentMilli: 1250});
    }
  });
  const store = db('ca'), readings = collection(store, 'meterReadings');
  const own = query(readings, where('generatorId','==','a'), where('subscriberId','==','one'));
  assert.equal((await assertSucceeds(getDocs(own))).size, 1);
  await assertFails(getDocs(query(readings, where('generatorId','==','a'))));
  await assertFails(getDoc(doc(readings,'other')));
  await assertFails(getDoc(doc(readings,'cross')));
  await assertFails(getDoc(doc(db('cb'), 'meterReadings', 'own')));
  await assertFails(updateDoc(doc(readings,'own'), {currentMilli: 0}));
});

test('owner can correct an unlinked subscriber phone but not an already linked phone', async () => {
  await env.withSecurityRulesDisabled(async ctx => {
    const demo = ctx.firestore();
    for (const [id,userId] of [['loose',''],['bound','ca']]) {
      await setDoc(doc(demo,'billingSubscribers',id), {
        generatorId:'a',name:'اسم',phone:'0591234567',address:'',number:id,
        previousMilli:0,averageMilli:0,recentDifferences:[],readerUid:'oa',
        userId,active:true,lastRoundId:'',linkPending:false
      });
    }
  });
  const owner = db('oa');
  await assertSucceeds(updateDoc(doc(owner,'billingSubscribers','loose'),{phone:'0561234567'}));
  await assertFails(updateDoc(doc(owner,'billingSubscribers','bound'),{phone:'0561234567'}));
  await assertSucceeds(updateDoc(doc(owner,'billingSubscribers','bound'),{name:'اسم محدث'}));
});

test('private subscription activation is atomic, one-time and tenant-scoped', async () => {
  const key = 'c'.repeat(64), sid = 'import_private', ah = 'activate-a', bh = 'activate-b';
  const ref = (f, c, id) => doc(f,c,id);
  const account = {
    generatorId:'a', name:'مشترك', phone:'', address:'', number:'KP7YMH9X2QT6VJ4S',
    previousMilli:0, averageMilli:0, recentDifferences:[], readerUid:'oa',
    userId:'', active:true, lastRoundId:'', linkPending:false, activationKey:key
  };
  await env.withSecurityRulesDisabled(async ctx => {
    const f = ctx.firestore();
    await setDoc(ref(f,'users',ah), {...profile('user','a','approved',ah), requiresBillingActivation:true});
    await setDoc(ref(f,'users',bh), {...profile('user','a','approved',bh), requiresBillingActivation:true});
    for(const [id, sub] of [['bill-existing',sid],['bill-other','unlinked-other']]) {
      await setDoc(ref(f,'cycleBills',id), {generatorId:'a', subscriberId:sub, userId:'', roundId:'round', published:true, amountAgorot:1000, paidAgorot:0, paymentSequence:0, pendingPaymentId:''});
    }
    await setDoc(ref(f,'meterReadings','reading-existing'), {generatorId:'a', subscriberId:sid, currentMilli:3000});
  });
  const o=db('oa'), a=db(ah), b=db(bh), c=db('cb');
  const register=writeBatch(o);
  register.set(ref(o,'billingSubscribers',sid),account);
  register.set(ref(o,'subscriptionActivation',key),{generatorId:'a',subscriberId:sid,claimedBy:''});
  register.set(ref(o,'readerSubscriberViews',sid),{generatorId:'a',readerUid:'oa',name:'مشترك',number:'',previousMilli:0});
  await assertSucceeds(register.commit());
  await assertFails(getDocs(collection(a, 'subscriptionActivation')));
  await assertFails(getDoc(ref(c,'subscriptionActivation',key)));
  await assertFails(getDoc(ref(db(ah,false),'subscriptionActivation',key)));
  await assertFails(getDoc(ref(a,'cycleBills','bill-existing')));
  await assertFails(updateDoc(ref(a,'subscriptionActivation',key),{claimedBy:ah}));
  await assertFails(setDoc(ref(a,'billingLinks',ah),{generatorId:'a',subscriberId:sid,activationKey:key}));
  await assertFails(updateDoc(ref(a,'billingSubscribers',sid),{userId:ah}));
  async function claim(f, uid, id) {
    const tx=writeBatch(f);
    tx.update(ref(f,'subscriptionActivation',key),{claimedBy:uid});
    tx.update(ref(f,'billingSubscribers',id),{userId:uid});
    tx.set(ref(f,'billingLinks',uid),{generatorId:'a',subscriberId:id,activationKey:key});
    return tx.commit();
  }
  await assertFails(claim(a,ah,'unlinked-other'));
  await assertSucceeds(claim(a,ah,sid));
  await assertFails(claim(b,bh,sid));
  await assertFails(getDoc(ref(b,'cycleBills','bill-existing')));
  await assertFails(getDoc(ref(a,'cycleBills','bill-other')));
  await assertSucceeds(getDoc(ref(a,'meterReadings','reading-existing')));
  assert.equal((await assertSucceeds(getDocs(query(collection(a,'cycleBills'),
    where('generatorId','==','a'),where('subscriberId','==',sid),where('published','==',true))))).size,1);
  const p=writeBatch(a), bid='bill-existing';
  p.update(ref(a,'cycleBills',bid),{pendingPaymentId:bid+'_1',paymentSequence:1});
  p.set(ref(a,'cyclePayments',bid+'_1'),{generatorId:'a',billId:bid,subscriberId:sid,userId:ah,roundId:'round',amountAgorot:500,date:Date.now(),reference:'demo',method:'cash',status:'pending',sequence:1,submittedAt:serverTimestamp()});
  await assertSucceeds(p.commit());
  await assertFails(getDoc(ref(b,'cyclePayments',bid+'_1')));
});

test('existing short numeric subscription links only to its previously authorized verified email', async () => {
  const key = 'a'.repeat(64), sid = 'import_002';
  const o = db('oa'), subscriber = db('ca'), wrong = db('impostor');
  const x = (f, group, id) => doc(f, group, id);
  await env.withSecurityRulesDisabled(async ctx => {
    const f = ctx.firestore();
    await setDoc(x(f,'users','impostor'),profile('user','a','approved','impostor'));
    await setDoc(x(f,'billingSubscribers',sid),{
      generatorId:'a',name:'مشترك',phone:'',address:'',number:'002',
      readerUid:'oa',userId:'',active:true,previousMilli:1200,averageMilli:0,
      recentDifferences:[],lastRoundId:'',linkPending:false
    });
  });
  function prepare(f, authorizedEmail) {
    const b = writeBatch(f);
    b.update(x(f,'billingSubscribers',sid),{activationKey:key});
    b.set(x(f,'subscriptionActivation',key),{
      generatorId:'a',subscriberId:sid,claimedBy:'',
      ...authorizedEmail && {authorizedEmail}
    });
    return b.commit();
  }
  await assertFails(prepare(o, null));
  await assertFails(prepare(db('ob'),'ca@example.test'));
  await assertSucceeds(prepare(o,'other@example.test'));
  await assertFails(getDoc(x(subscriber,'subscriptionActivation',key)));
  await assertSucceeds(updateDoc(x(o,'subscriptionActivation',key),{authorizedEmail:'ca@example.test'}));
  await assertFails(getDoc(x(wrong,'subscriptionActivation',key)));
  await assertFails(getDoc(x(db('ca',false),'subscriptionActivation',key)));
  await assertFails(getDoc(x(db('cb'),'subscriptionActivation',key)));
  await assertSucceeds(getDoc(x(subscriber,'subscriptionActivation',key)));
  function claim(f, uid) {
    const b = writeBatch(f);
    b.update(x(f,'subscriptionActivation',key),{claimedBy:uid});
    b.update(x(f,'billingSubscribers',sid),{userId:uid});
    b.set(x(f,'billingLinks',uid),{generatorId:'a',subscriberId:sid,activationKey:key});
    return b.commit();
  }
  await assertFails(claim(wrong,'impostor'));
  await assertSucceeds(claim(subscriber,'ca'));
  await assertFails(updateDoc(x(o,'subscriptionActivation',key),{authorizedEmail:'impostor@example.test'}));
});

test('verified consumer claims existing imported 002 without an email match or reimport', async () => {
  const {createHash} = await import('node:crypto');
  const hash=(gen,n)=>createHash('sha256').update(JSON.stringify([gen,n])).digest('hex');
  const number='002', key=hash('a',number), sid='import_'+key;
  const row={generatorId:'a',name:'سارة اختبار',phone:'0590000002',address:'غزة',number,previousMilli:456000,userId:'',active:true};
  const badKey=hash('a','003'), badSid='import_'+badKey;
  await env.withSecurityRulesDisabled(async ctx=>{
    await setDoc(doc(ctx.firestore(),'billingSubscribers',sid),row);
    await setDoc(doc(ctx.firestore(),'billingSubscribers',badSid),{...row,number:'004'});
    await setDoc(doc(ctx.firestore(),'cycleBills','old-bill'),{generatorId:'a',subscriberId:sid,userId:'',published:true});
    await setDoc(doc(ctx.firestore(),'users','other'),profile('user','a','approved','other'));
  });
  const claim=(f,uid,g='a',id=sid,k=key)=>{
    const b=writeBatch(f);
    b.set(doc(f,'subscriptionActivation',k),{generatorId:g,subscriberId:id,claimedBy:uid},{merge:true});
    b.update(doc(f,'billingSubscribers',id),{userId:uid,activationKey:k});
    b.set(doc(f,'billingLinks',uid),{generatorId:g,subscriberId:id,activationKey:k});
    return b.commit();
  };
  const a=db('ca');
  await assertFails(getDoc(doc(a,'billingSubscribers',sid)));
  await assertFails(getDocs(collection(a,'billingSubscribers')));
  await assertFails(claim(db('ca',false),'ca'));
  await assertFails(claim(db('cb'),'cb'));
  await assertFails(claim(a,'ca','a',badSid,badKey));
  await assertFails(updateDoc(doc(a,'billingSubscribers',sid),{userId:'ca',activationKey:key}));
  await assertSucceeds(claim(a,'ca'));
  const data=(await assertSucceeds(getDoc(doc(a,'billingSubscribers',sid)))).data();
  for(const k of ['name','phone','number','previousMilli'])assert.equal(data[k],row[k]);
  await assertSucceeds(getDoc(doc(a,'cycleBills','old-bill')));
  await assertFails(getDoc(doc(db('other'),'billingSubscribers',sid)));
  await assertFails(claim(db('other'),'other'));
});

test('closing a ten-subscriber round resumes from three without exposing a claimed numeric code', async () => {
  const {createHash} = await import('node:crypto');
  const gid='a', rid='resume', date=Date.UTC(2026,11,17), price=6000;
  const ids=Array.from({length:10},(_,i)=>'s'+i);
  const key=createHash('sha256').update(JSON.stringify([gid,'003'])).digest('hex');
  ids[3]='import_'+key;
  const ref=(f,col,id)=>doc(f,col,id);
  const summaries=[['total','all'],['month','2026-12'],['day','2026-12-17'],['round',rid]];
  const active={generatorId:gid,roundId:rid,status:'closing',date,cycleDays:10};
  await env.withSecurityRulesDisabled(async c=>{
    const f=c.firestore(), b=writeBatch(f);
    b.set(ref(f,'billingRounds',rid),{generatorId:gid,status:'closing',date,cycleDays:10,settings:{},subscriberIds:ids,createdBy:'oa'});
    b.set(ref(f,'readerRounds',gid),active);
    b.set(ref(f,'subscriptionActivation',key),{generatorId:gid,subscriberId:ids[3],claimedBy:'ca'});
    b.set(ref(f,'billingLinks','ca'),{generatorId:gid,subscriberId:ids[3],activationKey:key});
    for (let i=0;i<ids.length;i++){
      const sid=ids[i], bid=rid+'_'+sid, number=i===3?'003':String(101+i), userId=i===3?'ca':'';
      b.set(ref(f,'billingSubscribers',sid),{generatorId:gid,name:'مشترك '+i,phone:'',address:'',number,previousMilli:1000,averageMilli:0,recentDifferences:[],readerUid:'oa',userId,active:true,lastRoundId:'',...(i===3?{activationKey:key}:{})});
      b.set(ref(f,'readerSubscriberViews',sid),{generatorId:gid,name:'مشترك '+i,number,previousMilli:1000,readerUid:'oa'});
      b.set(ref(f,'meterAssignments',bid),{generatorId:gid,roundId:rid,readerUid:'oa'});
      b.set(ref(f,'meterReadings',bid),{generatorId:gid,roundId:rid,subscriberId:sid,previousMilli:1000,currentMilli:3000});
      b.set(ref(f,'accountBalances',sid),{generatorId:gid,subscriberId:sid,userId,billedAgorot:0,collectedAgorot:0});
    }
    await b.commit();
  });
  const summary=(kind,k)=>ref(dbOwner,'financeSummaries',gid+'_initial_'+kind+'_'+k);
  const dbOwner=db('oa'), bills=collection(dbOwner,'cycleBills');
  async function issue(sid, redact) {
    await runTransaction(dbOwner,async tx=>{
      const bill=ref(dbOwner,'cycleBills',rid+'_'+sid);
      if((await tx.get(bill)).exists()) return;
      const round=(await tx.get(ref(dbOwner,'billingRounds',rid))).data();
      assert.equal(round.status,'closing');
      const reading=(await tx.get(ref(dbOwner,'meterReadings',rid+'_'+sid))).data();
      const sub=ref(dbOwner,'billingSubscribers',sid), s=(await tx.get(sub)).data();
      const bal=ref(dbOwner,'accountBalances',sid), balance=(await tx.get(bal)).data();
      await tx.get(ref(dbOwner,'financeControl',gid));
      const before=await Promise.all(summaries.map(([kind,k])=>tx.get(summary(kind,k))));
      for(const [i,[kind,k]] of summaries.entries()){
        const next=(before[i].data()?.billedAgorot ?? 0)+price;
        tx.set(summary(kind,k),{generatorId:gid,generation:'initial',kind,key:k,billedAgorot:next,collectedAgorot:0,outstandingAgorot:next,costAgorot:0,fuelAgorot:0,maintenanceAgorot:0,wagesAgorot:0,equipmentAgorot:0,otherAgorot:0});
      }
      tx.set(bill,{generatorId:gid,subscriberId:sid,roundId:rid,userId:s.userId,name:s.name,date,snapshot:{amountAgorot:price},amountAgorot:price,paidAgorot:0,paymentSequence:0,pendingPaymentId:'',published:false,status:'unpaid',revision:0});
      tx.update(bal,{billedAgorot:balance.billedAgorot+price});
      tx.update(sub,{previousMilli:reading.currentMilli,lastRoundId:rid,recentDifferences:[2000],averageMilli:2000});
      tx.set(ref(dbOwner,'readerSubscriberViews',sid),{generatorId:gid,readerUid:s.readerUid,name:s.name,number:redact && s.activationKey?'':s.number,previousMilli:reading.currentMilli});
    },{maxAttempts:1});
  }
  const issued=()=>getDocs(query(bills,where('generatorId','==',gid),where('roundId','==',rid)));
  for(const sid of ids.slice(0,3))await assertSucceeds(issue(sid,false));
  const before=new Map((await issued()).docs.map(x=>[x.id,x.data()]));
  assert.equal(before.size,3);
  await assertFails(issue(ids[3],false));
  assert.equal((await issued()).size,3);
  for(const sid of ids)await assertSucceeds(issue(sid,true));
  const final=new Map((await issued()).docs.map(x=>[x.id,x.data()]));
  assert.equal(final.size,10);
  for(const [id,value] of before) assert.deepEqual(final.get(id),value);
  assert.equal((await getDoc(summary('round',rid))).data().billedAgorot,10*price);
  assert.equal((await getDoc(ref(dbOwner,'readerSubscriberViews',ids[3]))).data().number,'');
  const close=writeBatch(dbOwner);
  close.update(ref(dbOwner,'billingRounds',rid),{status:'closed'});
  close.update(ref(dbOwner,'readerRounds',gid),{status:'closed'});
  await assertSucceeds(close.commit());
});

const ownerPaymentAlert=(sourceId,extra={})=>({
  sourceId, generatorId:'a', userId:'oa', type:'paymentSubmitted',
  title:'دفعة جديدة بانتظار المراجعة', body:'راجع الدفعة من صفحة الفواتير.',
  read:false, createdAt:Date.now(), ...extra
});

test('verified cycle subscriber submits exact partial amount and atomically alerts only the owner',async()=>{
  await seedCycle();
  const o=db('oa'), c=db('ca'), id='round_ca_1';
  await updateDoc(doc(o,'cycleBills','round_ca'),{published:true});
  const payment={generatorId:'a',billId:'round_ca',subscriberId:'ca',userId:'ca',
    roundId:'round',amountAgorot:4000,date:Date.now(),reference:'00-REF-A7',
    method:'jawwalPay',status:'pending',sequence:1,submittedAt:serverTimestamp()};
  const notice=ownerPaymentAlert(id);
  const submit=(alert)=>{
    const b=writeBatch(c);
    b.set(doc(c,'cyclePayments',id),payment);
    b.update(doc(c,'cycleBills','round_ca'),{pendingPaymentId:id,paymentSequence:1});
    b.set(doc(c,'alerts','cycle_payment_'+id),alert);
    return b.commit();
  };
  await assertFails(setDoc(doc(c,'alerts','cycle_payment_'+id),notice));
  await assertFails(submit({...notice,userId:'ob'}));
  await assertSucceeds(submit(notice));
  const alert=await assertSucceeds(getDocs(query(collection(o,'alerts'),
    where('generatorId','==','a'),where('userId','==','oa'))));
  assert.equal(alert.size,1);
  assert.equal(alert.docs[0].data().type,'paymentSubmitted');
  for(const uid of ['ca','ob','cb']) {
    const f=db(uid);
    await assertFails(getDoc(doc(f,'alerts','cycle_payment_'+id)));
  }
  await assertFails(setDoc(doc(c,'alerts','cycle_payment_'+id+'_again'),notice));
  const approve=writeBatch(o);
  approve.update(doc(o,'cyclePayments',id),{
    status:'approved',reason:'',reviewedBy:'oa',reviewedAt:serverTimestamp()
  });
  approve.update(doc(o,'cycleBills','round_ca'),{
    paidAgorot:4000,pendingPaymentId:'',status:'partial'
  });
  approve.update(doc(o,'accountBalances','ca'),{collectedAgorot:4000});
  await assertSucceeds(approve.commit());
  const bill=(await assertSucceeds(getDoc(doc(c,'cycleBills','round_ca')))).data();
  assert.equal(bill.amountAgorot-bill.paidAgorot,6000);
  assert.equal(bill.status,'partial');
});

test('legacy bank receipt atomically alerts the generator owner exactly once',async()=>{
  const c=db('ca'), o=db('oa'), id='legacy_payment_ba_1';
  const notice=ownerPaymentAlert('ba',{legacyVersion:1});
  await assertFails(setDoc(doc(c,'alerts',id),notice));
  const b=writeBatch(c);
  b.update(doc(c,'bills','ba'),{
    status:'pendingReview',payment:{...pay(),reference:'00-AZ08',
      method:'bankOfPalestine',version:1}
  });
  b.set(doc(c,'alerts',id),notice);
  await assertSucceeds(b.commit());
  await assertSucceeds(getDoc(doc(o,'alerts',id)));
  await assertFails(setDoc(doc(c,'alerts','legacy_payment_ba_2'),{
    ...notice,legacyVersion:2
  }));
});

import {test} from 'node:test';
import assert from 'node:assert/strict';
if(process.env.FIREBASE_AUTH_EMULATOR_HOST!=='127.0.0.1:9099')throw new Error('Local demo Auth required');
const base='http://127.0.0.1:9099';
async function post(method,body){const r=await fetch(`${base}/identitytoolkit.googleapis.com/v1/accounts:${method}?key=emulator-only`,{method:'POST',headers:{'Content-Type':'application/json'},body:JSON.stringify(body)});const data=await r.json();if(!r.ok)throw new Error(data.error?.message?.split(' : ')[0]??'AUTH_ERROR');return data;}
async function oob(type,email){const data=await(await fetch(`${base}/emulator/v1/projects/demo-generator-portal/oobCodes`)).json();return data.oobCodes.filter(c=>c.requestType===type&&c.email===email).at(-1).oobCode;}
test('real email signup starts unverified; email action verifies the same UID',async()=>{
 const email='register@example.test';const account=await post('signUp',{email,password:'Strong123',returnSecureToken:true});
 const before=await post('lookup',{idToken:account.idToken});assert.equal(before.users[0].emailVerified,false);
 await post('sendOobCode',{requestType:'VERIFY_EMAIL',idToken:account.idToken});await post('update',{oobCode:await oob('VERIFY_EMAIL',email)});
 const signed=await post('signInWithPassword',{email,password:'Strong123',returnSecureToken:true});assert.equal(signed.localId,account.localId);
 const after=await post('lookup',{idToken:signed.idToken});assert.equal(after.users[0].emailVerified,true);
});
test('email password reset retains UID and invalidates old password',async()=>{
 const email='reset@example.test',account=await post('signUp',{email,password:'Strong123',returnSecureToken:true});
 await post('sendOobCode',{requestType:'PASSWORD_RESET',email});await post('resetPassword',{oobCode:await oob('PASSWORD_RESET',email),newPassword:'Changed123'});
 const signed=await post('signInWithPassword',{email,password:'Changed123',returnSecureToken:true});assert.equal(signed.localId,account.localId);
 await assert.rejects(post('signInWithPassword',{email,password:'Strong123',returnSecureToken:true}));
});

test('verified owner registers, super admin approves and owner can operate the generator', async () => {
 const {initializeApp, deleteApp} = await import('firebase/app');
 const {getAuth, connectAuthEmulator, signInWithEmailAndPassword} = await import('firebase/auth');
 const {getFirestore, connectFirestoreEmulator, doc, writeBatch, getDoc, updateDoc} = await import('firebase/firestore');
 const {initializeTestEnvironment, assertFails} = await import('@firebase/rules-unit-testing');
 const projectId = 'demo-generator-portal';
 const email = 'new-owner-e2e@example.test';
 const registration = await post('signUp',{email,password:'Strong123',returnSecureToken:true});
 await post('sendOobCode',{requestType:'VERIFY_EMAIL',idToken:registration.idToken});
 await post('update',{oobCode:await oob('VERIFY_EMAIL',email)});
 const app = initializeApp({projectId,apiKey:'emulator-only'}, 'owner-e2e');
 const auth = getAuth(app);
 connectAuthEmulator(auth, base, {disableWarnings:true});
 const owner = await signInWithEmailAndPassword(auth,email,'Strong123');
 assert.equal(owner.user.uid, registration.localId);
 assert.equal(owner.user.emailVerified, true);
 const db = getFirestore(app);
 connectFirestoreEmulator(db, '127.0.0.1', 8089);
 const env = await initializeTestEnvironment({projectId,firestore:{host:'127.0.0.1',port:8089}});
 try {
  const generatorId = 'owner-e2e-generator';
  const user = doc(db,'users',owner.user.uid);
  const generator = doc(db,'generators',generatorId);
  const profile = {role:'generator_owner',name:'مولد الاختبار',phone:'0591234567',address:'الحي',
    email,credentialVersion:2,generatorId,status:'pending',subscriptionStatus:'active',ampereLimit:0,createdAt:Date.now()};
  const generatorData = {name:profile.name,sector:'الحي',ownerUid:owner.user.uid,status:'pending',
    subscriptionStatus:'active',rejectionReason:'',createdAt:profile.createdAt,isOn:false,pricePerKwh:2};
  const registrationBatch = writeBatch(db);
  registrationBatch.set(user,profile);
  registrationBatch.set(generator,generatorData);
  await registrationBatch.commit();
  assert.equal((await getDoc(user)).data().status,'pending');
  await assertFails(updateDoc(generator,{isOn:true}));
  await assertFails(updateDoc(user,{status:'approved'}));
  await env.withSecurityRulesDisabled((context) => {
    const seed = context.firestore();
    return writeBatch(seed).set(doc(seed,'users','owner-e2e-super-admin'),{
      role:'super_admin',status:'approved',
    }).commit();
  });
  const reviewer = env.authenticatedContext('owner-e2e-super-admin',{email:'super@example.test',email_verified:true}).firestore();
  const approval = writeBatch(reviewer);
  approval.update(doc(reviewer,'generators',generatorId),{status:'approved'});
  approval.update(doc(reviewer,'users',owner.user.uid),{status:'approved'});
  approval.set(doc(reviewer,'generatorDirectory',generatorId),{
    name:generatorData.name,sector:generatorData.sector,status:'approved',subscriptionStatus:'active',
  });
  await approval.commit();
  assert.equal((await getDoc(user)).data().status,'approved');
  assert.equal((await getDoc(doc(db,'generatorDirectory',generatorId))).data().status,'approved');
  await updateDoc(generator,{isOn:true});
  assert.equal((await getDoc(generator)).data().isOn,true);
 } finally {
  await env.cleanup();
  await deleteApp(app);
 }
});

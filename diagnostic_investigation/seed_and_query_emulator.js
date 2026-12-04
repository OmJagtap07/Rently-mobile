const { initializeApp } = require('firebase-admin/app');
const { getAuth } = require('firebase-admin/auth');
const { getFirestore, FieldValue } = require('firebase-admin/firestore');

// Connect to Firestore and Auth emulators
process.env.FIRESTORE_EMULATOR_HOST = '127.0.0.1:8080';
process.env.FIREBASE_AUTH_EMULATOR_HOST = '127.0.0.1:9099';

const app = initializeApp({
  projectId: 'rently-app-staging',
});

const auth = getAuth(app);
const db = getFirestore(app);

async function run() {
  console.log('--- SEEDING EMULATOR FIXTURES ---');
  const landlordUid = 'test_landlord_inv_001';
  const email = 'landlord_inv@rently.test';

  // 1. Create or update user in Auth
  try {
    await auth.deleteUser(landlordUid);
  } catch (e) {}

  await auth.createUser({
    uid: landlordUid,
    email: email,
    password: 'password123',
    displayName: 'Investigation Landlord',
  });
  await auth.setCustomUserClaims(landlordUid, { role: 'landlord' });
  console.log('✓ Auth user created with role: landlord claim');

  // 2. Create user profile in Firestore
  await db.collection('users').doc(landlordUid).set({
    uid: landlordUid,
    email: email,
    role: 'landlord',
    fullName: 'Investigation Landlord',
    phone: '9876543210',
    onboardingCompleted: true,
    createdAt: FieldValue.serverTimestamp(),
    updatedAt: FieldValue.serverTimestamp(),
  });
  console.log('✓ Firestore user profile created');

  // 3. Create 1 property
  const propRef = db.collection('properties').doc('prop_inv_001');
  await propRef.set({
    name: 'Investigation Villa',
    address: '42 Baker Street',
    joinCode: 'INV420',
    landlordId: landlordUid,
    financialRevision: 0,
    createdAt: FieldValue.serverTimestamp(),
    updatedAt: FieldValue.serverTimestamp(),
  });
  console.log('✓ Property created: prop_inv_001');

  // 4. Create 1 unit
  const unitRef = db.collection('units').doc('unit_inv_001');
  await unitRef.set({
    landlordId: landlordUid,
    propertyId: 'prop_inv_001',
    unitNumber: '101',
    rentAmount: 20000,
    status: 'vacant',
    createdAt: FieldValue.serverTimestamp(),
    updatedAt: FieldValue.serverTimestamp(),
  });
  console.log('✓ Unit created: unit_inv_001');

  console.log('\n--- TESTING 4 REPOSITORY QUERIES ON FIRESTORE EMULATOR ---');

  // Query 1: Properties
  const q1 = await db.collection('properties').where('landlordId', '==', landlordUid).get();
  console.log(`Query 1 (properties): ${q1.docs.length} docs`);

  // Query 2: Units
  const q2 = await db.collection('units').where('landlordId', '==', landlordUid).get();
  console.log(`Query 2 (units): ${q2.docs.length} docs`);

  // Query 3: Pending Payments
  const q3 = await db.collection('payments')
    .where('landlordId', '==', landlordUid)
    .where('status', '==', 'pending_verification')
    .get();
  console.log(`Query 3 (pendingPayments): ${q3.docs.length} docs`);

  // Query 4: Recent Payments (Ordered by submittedAt desc, limit 5)
  try {
    const q4 = await db.collection('payments')
      .where('landlordId', '==', landlordUid)
      .orderBy('submittedAt', 'desc')
      .limit(5)
      .get();
    console.log(`Query 4 (recentPayments with orderBy): ${q4.docs.length} docs`);
  } catch (err) {
    console.error('Query 4 ERROR:', err.message);
  }

  console.log('\n✓ All 4 queries tested on Firestore emulator.');
}

run().catch((err) => {
  console.error('Fatal error:', err);
  process.exit(1);
});

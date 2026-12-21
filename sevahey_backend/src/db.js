import { GridFSBucket, MongoClient } from 'mongodb';

export async function connect(uri, dbName) {
  const client = new MongoClient(uri, {
    maxPoolSize: 20,
    serverSelectionTimeoutMS: 10_000,
  });
  await client.connect();
  const db = client.db(dbName);

  const requests = db.collection('requests');
  const updates = db.collection('updates');
  const shifts = db.collection('shifts');
  const users = db.collection('users');
  const photos = new GridFSBucket(db, { bucketName: 'photos' });

  // Unique idempotency keys are what make retries safe: a second insert with
  // the same key fails with code 11000 and we return the first record.
  await requests.createIndex(
    { idempotencyKey: 1 },
    { unique: true, partialFilterExpression: { idempotencyKey: { $type: 'string' } } },
  );
  await requests.createIndex({ familyId: 1, date: -1 });
  // The Sevak list query is { $or: [{ status: 'requested' }, { sevakName }] };
  // each branch gets its own index so neither needs a collection scan.
  await requests.createIndex({ status: 1, date: 1 });
  await requests.createIndex({ sevakId: 1, date: 1 });
  await updates.createIndex({ idempotencyKey: 1 }, { unique: true });
  await updates.createIndex({ requestId: 1, createdAt: 1 });
  await shifts.createIndex({ sevakId: 1, date: 1, slot: 1 }, { unique: true });
  await users.createIndex({ loginId: 1 }, { unique: true });

  return { client, db, requests, updates, shifts, photos, users };
}

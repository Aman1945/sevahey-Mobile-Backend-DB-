// Runs the API against tiny in-memory fakes (no MongoDB needed) and checks
// the retry-safety rules. Usage: npm run smoke
import assert from 'node:assert/strict';
import { ObjectId } from 'mongodb';

import { createApp } from '../src/app.js';

function fakeCollection(uniqueField) {
  const docs = [];
  const matches = (d, q) =>
    Object.entries(q).every(([k, v]) => {
      if (v && typeof v === 'object' && '$in' in v) return v.$in.some((x) => String(x) === String(d[k]));
      if (v && typeof v === 'object' && '$or' in v) return true;
      return String(d[k]) === String(v);
    });
  const find = (q) => (q.$or ? docs.filter((d) => q.$or.some((o) => matches(d, o))) : docs.filter((d) => matches(d, q)));
  return {
    docs,
    async findOne(q) { return find(q)[0] ?? null; },
    async insertOne(doc) {
      if (uniqueField && docs.some((d) => d[uniqueField] === doc[uniqueField])) {
        throw Object.assign(new Error('dup'), { code: 11000 });
      }
      const _id = new ObjectId();
      docs.push({ ...doc, _id });
      return { insertedId: _id };
    },
    async findOneAndUpdate(q, u) {
      const d = find(q)[0];
      if (!d) return null;
      Object.assign(d, u.$set);
      return d;
    },
    async updateMany(q, u) { for (const d of find(q)) Object.assign(d, u.$set); },
    async updateOne(q, u) {
      const d = find(q)[0];
      if (d) Object.assign(d, u.$set);
      else docs.push({ ...q, ...u.$set, _id: new ObjectId() });
    },
    async countDocuments(q) { return find(q).length; },
    find(q) {
      const list = find(q);
      const cursor = { sort: () => cursor, limit: () => cursor, toArray: async () => list };
      return cursor;
    },
  };
}

const photosStored = [];
const fakePhotos = {
  openUploadStream() {
    const id = new ObjectId();
    const handlers = {};
    return {
      id,
      on(ev, fn) { handlers[ev] = fn; return this; },
      end(buf) { photosStored.push({ id, size: buf.length }); setImmediate(() => handlers.finish()); },
    };
  },
  async delete() {},
};

const db = {
  requests: fakeCollection('idempotencyKey'),
  updates: fakeCollection('idempotencyKey'),
  shifts: fakeCollection(),
  photos: fakePhotos,
};
const server = createApp(db).listen(0);
const base = `http://127.0.0.1:${server.address().port}`;

try {
  const booking = {
    familyName: 'Sharma', sevaType: 'Archana', place: 'Siddhivinayak',
    date: '2026-12-25T00:00:00.000Z', notes: '',
  };
  const book = () => fetch(`${base}/requests`, {
    method: 'POST',
    headers: { 'Content-Type': 'application/json', 'Idempotency-Key': 'book-1' },
    body: JSON.stringify(booking),
  });
  const b1 = await book();
  const b2 = await book();
  assert.equal(b1.status, 201);
  assert.equal(b2.status, 200);
  const seva = await b1.json();
  assert.equal((await b2.json()).id, seva.id);
  assert.equal(db.requests.docs.length, 1, 'retrying a booking must not book twice');

  const accept = await fetch(`${base}/requests/${seva.id}/accept`, {
    method: 'POST', headers: { 'Content-Type': 'application/json' },
    body: JSON.stringify({ sevakName: 'Ravi' }),
  });
  assert.equal(accept.status, 200);
  const other = await fetch(`${base}/requests/${seva.id}/accept`, {
    method: 'POST', headers: { 'Content-Type': 'application/json' },
    body: JSON.stringify({ sevakName: 'Someone else' }),
  });
  assert.equal(other.status, 409);

  const sendUpdate = () => {
    const form = new FormData();
    form.set('text', 'Reached the temple');
    form.set('photo', new Blob([new Uint8Array([1, 2, 3])], { type: 'image/jpeg' }), 'p.jpg');
    return fetch(`${base}/requests/${seva.id}/updates`, {
      method: 'POST', headers: { 'Idempotency-Key': 'upd-1' }, body: form,
    });
  };
  const u1 = await sendUpdate();
  const u2 = await sendUpdate(); // the app retrying after a dropped reply
  assert.equal(u1.status, 201);
  assert.equal(u2.status, 200);
  const upd = await u1.json();
  assert.equal((await u2.json()).id, upd.id);
  assert.equal(db.updates.docs.length, 1, 'retrying an upload must not duplicate it');
  assert.equal(photosStored.length, 1, 'photo stored once');
  assert.ok(upd.photoPath);

  const seen = async () =>
    (await (await fetch(`${base}/updates/seen-status`, {
      method: 'POST', headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({ ids: [upd.id] }),
    })).json()).statuses[upd.id];
  assert.equal(await seen(), false);
  await fetch(`${base}/requests/${seva.id}/updates?viewer=family`);
  assert.equal(await seen(), true, 'family opening updates marks them received');

  const missing = await fetch(`${base}/requests/${new ObjectId()}/updates`, {
    method: 'POST', headers: { 'Idempotency-Key': 'upd-2' }, body: new FormData(),
  });
  assert.equal(missing.status, 404);

  console.log('smoke test passed');
} finally {
  server.close();
}

// Runs the API against tiny in-memory fakes (no MongoDB needed) and checks
// the retry-safety rules. Usage: npm run smoke
import assert from 'node:assert/strict';
import { ObjectId } from 'mongodb';

import { createApp } from '../src/app.js';
import { hashPassword } from '../src/auth.js';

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
  users: fakeCollection('loginId'),
  photos: fakePhotos,
};
const passwordHash = await hashPassword('pw-123');
for (const [loginId, name, role] of [
  ['public01', 'Sharma', 'family'], ['public02', 'Iyer', 'family'],
  ['sevak01', 'Ravi', 'sevak'], ['sevak02', 'Someone else', 'sevak'],
]) await db.users.insertOne({ loginId, name, role, passwordHash });

const server = createApp(db, { authSecret: 'x'.repeat(32) }).listen(0);
const base = `http://127.0.0.1:${server.address().port}`;
const login = (loginId, role, password = 'pw-123') => fetch(`${base}/auth/login`, {
  method: 'POST', headers: { 'Content-Type': 'application/json' },
  body: JSON.stringify({ loginId, password, role }),
});
const tokenOf = async (loginId, role) => ({ Authorization: `Bearer ${(await (await login(loginId, role)).json()).token}` });

try {
  // --- auth
  assert.equal((await login('public01', 'family', 'wrong')).status, 401, 'wrong password');
  assert.equal((await login('sevak01', 'family')).status, 403, 'Sevak ID on the Public tab');
  assert.equal((await fetch(`${base}/requests`)).status, 401, 'no token, no data');
  assert.equal((await fetch(`${base}/requests`, { headers: { Authorization: 'Bearer forged.sig' } })).status, 401);
  const fam = await tokenOf('public01', 'family');
  const fam2 = await tokenOf('public02', 'family');
  const ravi = await tokenOf('sevak01', 'sevak');
  const other2 = await tokenOf('sevak02', 'sevak');
  assert.equal((await (await fetch(`${base}/auth/me`, { headers: ravi })).json()).name, 'Ravi');

  const booking = {
    familyName: 'Sharma', sevaType: 'Archana', place: 'Siddhivinayak',
    date: '2026-12-25T00:00:00.000Z', notes: '',
  };
  const book = () => fetch(`${base}/requests`, {
    method: 'POST',
    headers: { ...fam, 'Content-Type': 'application/json', 'Idempotency-Key': 'book-1' },
    body: JSON.stringify(booking),
  });
  const b1 = await book();
  const b2 = await book();
  assert.equal(b1.status, 201);
  assert.equal(b2.status, 200);
  const seva = await b1.json();
  assert.equal((await b2.json()).id, seva.id);
  assert.equal(db.requests.docs.length, 1, 'retrying a booking must not book twice');
  const asSevak = await fetch(`${base}/requests`, {
    method: 'POST', headers: { ...ravi, 'Content-Type': 'application/json', 'Idempotency-Key': 'book-2' },
    body: JSON.stringify(booking),
  });
  assert.equal(asSevak.status, 403, 'a Sevak cannot book');
  const otherFamilyList = await (await fetch(`${base}/requests`, { headers: fam2 })).json();
  assert.equal(otherFamilyList.length, 0, 'a family sees only its own sevas');

  const accept = await fetch(`${base}/requests/${seva.id}/accept`, { method: 'POST', headers: ravi });
  assert.equal(accept.status, 200);
  assert.equal((await accept.json()).sevakName, 'Ravi');
  const other = await fetch(`${base}/requests/${seva.id}/accept`, { method: 'POST', headers: other2 });
  assert.equal(other.status, 409);
  const famAccept = await fetch(`${base}/requests/${seva.id}/accept`, { method: 'POST', headers: fam });
  assert.equal(famAccept.status, 403, 'a family cannot accept');

  const sendUpdate = () => {
    const form = new FormData();
    form.set('text', 'Reached the temple');
    // Sent as octet-stream, like Dart's http package does: detected from the bytes.
    const jpeg = new Uint8Array([0xff, 0xd8, 0xff, 0xe0, 0, 0x10, 0x4a, 0x46, 0x49, 0x46, 0, 1]);
    form.set('photo', new Blob([jpeg], { type: 'application/octet-stream' }), 'p.jpg');
    return fetch(`${base}/requests/${seva.id}/updates`, {
      method: 'POST', headers: { ...ravi, 'Idempotency-Key': 'upd-1' }, body: form,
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
      method: 'POST', headers: { ...ravi, 'Content-Type': 'application/json' },
      body: JSON.stringify({ ids: [upd.id] }),
    })).json()).statuses[upd.id];
  assert.equal(await seen(), false);
  assert.equal((await fetch(`${base}/requests/${seva.id}/updates?viewer=family`, { headers: fam2 })).status, 404,
    'another family cannot read the updates');
  assert.equal(await seen(), false);
  await fetch(`${base}/requests/${seva.id}/updates?viewer=family`, { headers: fam });
  assert.equal(await seen(), true, 'family opening updates marks them received');

  const notPhoto = new FormData();
  notPhoto.set('photo', new Blob([new Uint8Array(20)], { type: 'image/jpeg' }), 'x.jpg');
  const bad = await fetch(`${base}/requests/${seva.id}/updates`, {
    method: 'POST', headers: { ...ravi, 'Idempotency-Key': 'upd-3' }, body: notPhoto,
  });
  assert.equal(bad.status, 415, 'a file that is not an image is refused');

  const missing = await fetch(`${base}/requests/${new ObjectId()}/updates`, {
    method: 'POST', headers: { ...ravi, 'Idempotency-Key': 'upd-2' }, body: new FormData(),
  });
  assert.equal(missing.status, 404);

  console.log('smoke test passed');
} finally {
  server.close();
}

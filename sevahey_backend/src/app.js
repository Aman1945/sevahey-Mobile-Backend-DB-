import express from 'express';
import multer from 'multer';
import { ObjectId } from 'mongodb';

import { ROLES, signToken, toUser, verifyPassword, verifyToken } from './auth.js';

const SEVA_STATUSES = ['requested', 'assigned', 'completed'];
const SLOTS = ['morning', 'evening'];

class HttpError extends Error {
  constructor(status, message) {
    super(message);
    this.status = status;
  }
}

// Express 4 does not catch rejected promises by itself.
const ah = (fn) => (req, res, next) => Promise.resolve(fn(req, res, next)).catch(next);

const isDuplicateKey = (err) => err && err.code === 11000;

function parseId(value) {
  return typeof value === 'string' && /^[a-f\d]{24}$/i.test(value) ? new ObjectId(value) : null;
}

function requireText(body, field, max = 200) {
  const v = typeof body[field] === 'string' ? body[field].trim() : '';
  if (!v) throw new HttpError(400, `Please fill in ${field}.`);
  if (v.length > max) throw new HttpError(400, `${field} is too long.`);
  return v;
}

function requireKey(req) {
  const key = req.get('Idempotency-Key');
  if (!key || key.length > 100) throw new HttpError(400, 'Missing Idempotency-Key header.');
  return key;
}

const toRequest = (d) => ({
  id: d._id.toHexString(),
  familyName: d.familyName,
  sevaType: d.sevaType,
  place: d.place,
  date: d.date.toISOString(),
  notes: d.notes ?? '',
  status: d.status,
  sevakName: d.sevakName ?? null,
});

const toUpdate = (d) => ({
  id: d._id.toHexString(),
  requestId: d.requestId.toHexString(),
  text: d.text ?? '',
  photoPath: d.photoId ? `/updates/${d._id.toHexString()}/photo` : null,
  createdAt: d.createdAt.toISOString(),
  seenByFamily: !!d.seenByFamily,
});

/** The family who booked it, or the Sevak doing it. */
const canSee = (req, seva) =>
  req.user.role === 'family' ? seva.familyId === req.user.uid : seva.sevakId === req.user.uid;

/**
 * Reads the first bytes of the file. Phones often send photos as
 * application/octet-stream, so the declared type alone is not enough.
 */
function detectImageType(buf) {
  if (!buf || buf.length < 12) return null;
  if (buf[0] === 0xff && buf[1] === 0xd8 && buf[2] === 0xff) return 'image/jpeg';
  if (buf.subarray(0, 8).equals(Buffer.from([0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a]))) return 'image/png';
  if (buf.subarray(0, 4).toString('latin1') === 'GIF8') return 'image/gif';
  if (buf.subarray(0, 4).toString('latin1') === 'RIFF' && buf.subarray(8, 12).toString('latin1') === 'WEBP') return 'image/webp';
  if (buf.subarray(0, 2).toString('latin1') === 'BM') return 'image/bmp';
  if (buf.subarray(4, 8).toString('latin1') === 'ftyp') {
    const brand = buf.subarray(8, 12).toString('latin1');
    if (['avif', 'avis'].includes(brand)) return 'image/avif';
    if (['heic', 'heix', 'hevc', 'hevx', 'heim', 'heis', 'mif1', 'msf1', 'heif'].includes(brand)) return 'image/heic';
  }
  return null;
}

function savePhoto(photos, file, idempotencyKey) {
  return new Promise((resolve, reject) => {
    const up = photos.openUploadStream(file.originalname || 'photo.jpg', {
      metadata: { contentType: file.detectedType, idempotencyKey },
    });
    up.on('error', reject);
    up.on('finish', () => resolve(up.id));
    up.end(file.buffer);
  });
}

export function createApp(
  { requests, updates, shifts, photos, users },
  { maxPhotoMb = 8, authSecret } = {},
) {
  if (!authSecret) throw new Error('createApp needs authSecret.');
  const app = express();
  app.disable('x-powered-by');
  app.use(express.json({ limit: '100kb' }));

  // Every route below /auth needs a signed-in user. req.user = { uid, role, name }.
  const auth = (req, res, next) => {
    const header = req.get('Authorization') ?? '';
    const user = verifyToken(header.startsWith('Bearer ') ? header.slice(7) : null, authSecret);
    if (!user) return next(new HttpError(401, 'Please sign in again.'));
    req.user = user;
    return next();
  };
  const only = (role) => (req, res, next) =>
    next(req.user.role === role ? undefined : new HttpError(403,
      role === 'sevak' ? 'Only a Sevak account can do this.' : 'Only a Public account can do this.'));
  const isFamily = (req) => req.user.role === 'family';

  const upload = multer({
    storage: multer.memoryStorage(),
    limits: { fileSize: maxPhotoMb * 1024 * 1024, files: 1 },
  });

  app.get('/health', (req, res) => res.json({ ok: true }));

  // ------------------------------------------------------------ auth

  app.post('/auth/login', ah(async (req, res) => {
    const body = req.body ?? {};
    const loginId = requireText(body, 'loginId', 100).toLowerCase();
    const password = typeof body.password === 'string' ? body.password : '';
    if (!password) throw new HttpError(400, 'Please enter your password.');
    const role = ROLES.includes(body.role) ? body.role : null;

    const user = await users.findOne({ loginId });
    if (!user || !(await verifyPassword(password, user.passwordHash))) {
      throw new HttpError(401, 'Login ID or password is wrong.');
    }
    if (role && user.role !== role) {
      throw new HttpError(403, user.role === 'sevak'
        ? 'This is a Sevak ID. Choose Sevak to sign in.'
        : 'This is a Public ID. Choose Public to sign in.');
    }
    res.json({ token: signToken(user, authSecret), user: toUser(user) });
  }));

  app.use(auth);

  app.get('/auth/me', ah(async (req, res) => {
    const user = await users.findOne({ _id: new ObjectId(req.user.uid) });
    if (!user) throw new HttpError(401, 'Please sign in again.');
    res.json(toUser(user));
  }));

  // ------------------------------------------------------------ requests

  app.post('/requests', only('family'), ah(async (req, res) => {
    const idempotencyKey = requireKey(req);
    const existing = await requests.findOne({ idempotencyKey });
    if (existing) return res.status(200).json(toRequest(existing));

    const body = req.body ?? {};
    const date = new Date(body.date);
    if (Number.isNaN(date.getTime())) throw new HttpError(400, 'Please choose a valid date.');
    const doc = {
      idempotencyKey,
      familyId: req.user.uid,
      familyName: req.user.name,
      sevaType: requireText(body, 'sevaType', 100),
      place: requireText(body, 'place', 200),
      notes: typeof body.notes === 'string' ? body.notes.trim().slice(0, 2000) : '',
      date,
      status: 'requested',
      sevakId: null,
      sevakName: null,
      createdAt: new Date(),
    };
    try {
      const r = await requests.insertOne(doc);
      return res.status(201).json(toRequest({ ...doc, _id: r.insertedId }));
    } catch (err) {
      // Two retries raced each other: return the one that won.
      if (!isDuplicateKey(err)) throw err;
      return res.status(200).json(toRequest(await requests.findOne({ idempotencyKey })));
    }
  }));

  app.get('/requests', ah(async (req, res) => {
    // Who is asking decides what they see; query parameters are ignored.
    const { uid } = req.user;
    const docs = isFamily(req)
      ? await requests.find({ familyId: uid }).sort({ date: -1 }).limit(200).toArray()
      : await requests
        .find({ $or: [{ status: 'requested' }, { sevakId: uid }] })
        .sort({ date: 1 })
        .limit(200)
        .toArray();
    res.json(docs.map(toRequest));
  }));

  app.post('/requests/:id/accept', only('sevak'), ah(async (req, res) => {
    const _id = parseId(req.params.id);
    if (!_id) throw new HttpError(404, 'This seva no longer exists.');
    const { uid: sevakId, name: sevakName } = req.user;

    const updated = await requests.findOneAndUpdate(
      { _id, status: 'requested' },
      { $set: { status: 'assigned', sevakId, sevakName, assignedAt: new Date() } },
      { returnDocument: 'after' },
    );
    if (updated) return res.json(toRequest(updated));

    const doc = await requests.findOne({ _id });
    if (!doc) throw new HttpError(404, 'This seva no longer exists.');
    // Same Sevak tapping Accept twice (e.g. a retry) is fine.
    if (doc.sevakId === sevakId) return res.json(toRequest(doc));
    throw new HttpError(409, 'Another Sevak already accepted this seva.');
  }));

  app.post('/requests/:id/complete', only('sevak'), ah(async (req, res) => {
    const _id = parseId(req.params.id);
    if (!_id) throw new HttpError(404, 'This seva no longer exists.');
    const updated = await requests.findOneAndUpdate(
      { _id, sevakId: req.user.uid, status: { $in: ['assigned', 'completed'] } },
      { $set: { status: 'completed', completedAt: new Date() } },
      { returnDocument: 'after' },
    );
    if (updated) return res.json(toRequest(updated));
    const doc = await requests.findOne({ _id });
    if (!doc) throw new HttpError(404, 'This seva no longer exists.');
    if (doc.sevakId && doc.sevakId !== req.user.uid) {
      throw new HttpError(403, 'Another Sevak is doing this seva.');
    }
    throw new HttpError(409, 'Accept this seva before marking it completed.');
  }));

  // ------------------------------------------------------------ updates

  app.post('/requests/:id/updates', only('sevak'), upload.single('photo'), ah(async (req, res) => {
    const idempotencyKey = requireKey(req);

    // A retry of something we already stored: answer with the same id.
    const existing = await updates.findOne({ idempotencyKey });
    if (existing) return res.status(200).json(toUpdate(existing));

    const requestId = parseId(req.params.id);
    const seva = requestId && (await requests.findOne({ _id: requestId }));
    if (!seva) throw new HttpError(404, 'This seva no longer exists.');
    if (seva.sevakId !== req.user.uid) throw new HttpError(403, 'Accept this seva before sending updates.');

    const text = typeof req.body?.text === 'string' ? req.body.text.trim() : '';
    if (text.length > 1000) throw new HttpError(400, 'The note is too long.');
    if (!text && !req.file) throw new HttpError(400, 'Write a note or add a photo.');
    if (req.file) {
      req.file.detectedType = detectImageType(req.file.buffer);
      if (!req.file.detectedType) throw new HttpError(415, 'Only photos can be attached.');
    }

    const photoId = req.file ? await savePhoto(photos, req.file, idempotencyKey) : null;
    const doc = {
      idempotencyKey,
      requestId,
      text,
      photoId,
      createdAt: new Date(),
      seenByFamily: false,
      seenAt: null,
    };
    try {
      const r = await updates.insertOne(doc);
      return res.status(201).json(toUpdate({ ...doc, _id: r.insertedId }));
    } catch (err) {
      if (!isDuplicateKey(err)) throw err;
      if (photoId) await photos.delete(photoId).catch(() => {});
      return res.status(200).json(toUpdate(await updates.findOne({ idempotencyKey })));
    }
  }));

  app.get('/requests/:id/updates', ah(async (req, res) => {
    const requestId = parseId(req.params.id);
    const seva = requestId && (await requests.findOne({ _id: requestId }));
    if (!seva || !canSee(req, seva)) throw new HttpError(404, 'This seva no longer exists.');
    if (isFamily(req) && req.query.viewer === 'family') {
      // The family opened the updates: this is the "Family received it" signal.
      await updates.updateMany(
        { requestId, seenByFamily: false },
        { $set: { seenByFamily: true, seenAt: new Date() } },
      );
    }
    const docs = await updates
      .find({ requestId }, { projection: { idempotencyKey: 0, seenAt: 0 } })
      .sort({ createdAt: 1 })
      .limit(500)
      .toArray();
    res.json(docs.map(toUpdate));
  }));

  app.post('/updates/seen-status', ah(async (req, res) => {
    const ids = Array.isArray(req.body?.ids) ? req.body.ids.slice(0, 200) : [];
    const objectIds = ids.map(parseId).filter(Boolean);
    const docs = await updates
      .find({ _id: { $in: objectIds } }, { projection: { seenByFamily: 1 } })
      .toArray();
    const statuses = Object.fromEntries(ids.map((id) => [id, false]));
    for (const d of docs) statuses[d._id.toHexString()] = !!d.seenByFamily;
    res.json({ statuses });
  }));

  app.get('/updates/:id/photo', ah(async (req, res) => {
    const _id = parseId(req.params.id);
    const doc = _id && (await updates.findOne({ _id }));
    if (!doc || !doc.photoId) throw new HttpError(404, 'Photo not found.');
    const seva = await requests.findOne({ _id: doc.requestId });
    if (!seva || !canSee(req, seva)) throw new HttpError(404, 'Photo not found.');
    // A stored photo never changes, so the phone may cache it for good and
    // re-download nothing; a repeat request with the same ETag gets 304.
    const etag = `"${doc.photoId.toHexString()}"`;
    res.set('ETag', etag);
    res.set('Cache-Control', 'private, max-age=31536000, immutable');
    if (req.get('If-None-Match') === etag) return res.status(304).end();

    const file = await photos.find({ _id: doc.photoId }).next();
    if (!file) throw new HttpError(404, 'Photo not found.');
    res.set('Content-Type', file.metadata?.contentType || 'image/jpeg');
    res.set('Content-Length', String(file.length));
    photos
      .openDownloadStream(doc.photoId)
      .on('error', () => res.destroy())
      .pipe(res);
  }));

  // ------------------------------------------------------------ shifts

  app.get('/shifts', only('sevak'), ah(async (req, res) => {
    const docs = await shifts
      .find({ sevakId: req.user.uid }, { projection: { _id: 0, date: 1, slot: 1, available: 1 } })
      .toArray();
    res.json(docs);
  }));

  app.put('/shifts', only('sevak'), ah(async (req, res) => {
    const body = req.body ?? {};
    const { uid: sevakId, name: sevakName } = req.user;
    if (typeof body.date !== 'string' || !/^\d{4}-\d{2}-\d{2}$/.test(body.date)) {
      throw new HttpError(400, 'Date must look like 2026-12-21.');
    }
    if (!SLOTS.includes(body.slot)) throw new HttpError(400, 'Slot must be morning or evening.');
    if (typeof body.available !== 'boolean') throw new HttpError(400, 'available must be true or false.');
    // Setting the same value twice is harmless, so this is safe to retry.
    await shifts.updateOne(
      { sevakId, date: body.date, slot: body.slot },
      { $set: { sevakName, available: body.available, updatedAt: new Date() } },
      { upsert: true },
    );
    res.json({ date: body.date, slot: body.slot, available: body.available });
  }));

  // ------------------------------------------------------------ errors

  app.use((req, res) => res.status(404).json({ error: 'Not found.' }));

  // eslint-disable-next-line no-unused-vars
  app.use((err, req, res, next) => {
    if (err instanceof HttpError) return res.status(err.status).json({ error: err.message });
    if (err instanceof multer.MulterError) {
      const tooBig = err.code === 'LIMIT_FILE_SIZE';
      return res
        .status(tooBig ? 413 : 400)
        .json({ error: tooBig ? `Photo is larger than ${maxPhotoMb} MB.` : 'Could not read the upload.' });
    }
    if (err.type === 'entity.parse.failed') return res.status(400).json({ error: 'Invalid JSON.' });
    console.error(err);
    return res.status(500).json({ error: 'Something went wrong on our side. Please try again.' });
  });

  return app;
}

export { SEVA_STATUSES };

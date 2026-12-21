import express from 'express';
import multer from 'multer';
import { ObjectId } from 'mongodb';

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

function savePhoto(photos, file, idempotencyKey) {
  return new Promise((resolve, reject) => {
    const up = photos.openUploadStream(file.originalname || 'photo.jpg', {
      metadata: { contentType: file.mimetype, idempotencyKey },
    });
    up.on('error', reject);
    up.on('finish', () => resolve(up.id));
    up.end(file.buffer);
  });
}

export function createApp({ requests, updates, shifts, photos }, { maxPhotoMb = 8 } = {}) {
  const app = express();
  app.disable('x-powered-by');
  app.use(express.json({ limit: '100kb' }));

  const upload = multer({
    storage: multer.memoryStorage(),
    limits: { fileSize: maxPhotoMb * 1024 * 1024, files: 1 },
  });

  app.get('/health', (req, res) => res.json({ ok: true }));

  // ------------------------------------------------------------ requests

  app.post('/requests', ah(async (req, res) => {
    const idempotencyKey = requireKey(req);
    const existing = await requests.findOne({ idempotencyKey });
    if (existing) return res.status(200).json(toRequest(existing));

    const body = req.body ?? {};
    const date = new Date(body.date);
    if (Number.isNaN(date.getTime())) throw new HttpError(400, 'Please choose a valid date.');
    const doc = {
      idempotencyKey,
      familyName: requireText(body, 'familyName', 100),
      sevaType: requireText(body, 'sevaType', 100),
      place: requireText(body, 'place', 200),
      notes: typeof body.notes === 'string' ? body.notes.trim().slice(0, 2000) : '',
      date,
      status: 'requested',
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
    const { familyName, sevakName } = req.query;
    let docs;
    if (typeof familyName === 'string' && familyName) {
      docs = await requests.find({ familyName }).sort({ date: -1 }).limit(200).toArray();
    } else if (typeof sevakName === 'string' && sevakName) {
      docs = await requests
        .find({ $or: [{ status: 'requested' }, { sevakName }] })
        .sort({ date: 1 })
        .limit(200)
        .toArray();
    } else {
      throw new HttpError(400, 'Pass familyName or sevakName.');
    }
    res.json(docs.map(toRequest));
  }));

  app.post('/requests/:id/accept', ah(async (req, res) => {
    const _id = parseId(req.params.id);
    if (!_id) throw new HttpError(404, 'This seva no longer exists.');
    const sevakName = requireText(req.body ?? {}, 'sevakName', 100);

    const updated = await requests.findOneAndUpdate(
      { _id, status: 'requested' },
      { $set: { status: 'assigned', sevakName, assignedAt: new Date() } },
      { returnDocument: 'after' },
    );
    if (updated) return res.json(toRequest(updated));

    const doc = await requests.findOne({ _id });
    if (!doc) throw new HttpError(404, 'This seva no longer exists.');
    // Same Sevak tapping Accept twice (e.g. a retry) is fine.
    if (doc.sevakName === sevakName) return res.json(toRequest(doc));
    throw new HttpError(409, 'Another Sevak already accepted this seva.');
  }));

  app.post('/requests/:id/complete', ah(async (req, res) => {
    const _id = parseId(req.params.id);
    if (!_id) throw new HttpError(404, 'This seva no longer exists.');
    const updated = await requests.findOneAndUpdate(
      { _id, status: { $in: ['assigned', 'completed'] } },
      { $set: { status: 'completed', completedAt: new Date() } },
      { returnDocument: 'after' },
    );
    if (updated) return res.json(toRequest(updated));
    const exists = await requests.countDocuments({ _id }, { limit: 1 });
    if (!exists) throw new HttpError(404, 'This seva no longer exists.');
    throw new HttpError(409, 'Accept this seva before marking it completed.');
  }));

  // ------------------------------------------------------------ updates

  app.post('/requests/:id/updates', upload.single('photo'), ah(async (req, res) => {
    const idempotencyKey = requireKey(req);

    // A retry of something we already stored: answer with the same id.
    const existing = await updates.findOne({ idempotencyKey });
    if (existing) return res.status(200).json(toUpdate(existing));

    const requestId = parseId(req.params.id);
    const seva = requestId && (await requests.findOne({ _id: requestId }));
    if (!seva) throw new HttpError(404, 'This seva no longer exists.');

    const text = typeof req.body?.text === 'string' ? req.body.text.trim() : '';
    if (text.length > 1000) throw new HttpError(400, 'The note is too long.');
    if (!text && !req.file) throw new HttpError(400, 'Write a note or add a photo.');
    if (req.file && !req.file.mimetype.startsWith('image/')) {
      throw new HttpError(415, 'Only photos can be attached.');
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
    if (!requestId) throw new HttpError(404, 'This seva no longer exists.');
    if (req.query.viewer === 'family') {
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

  app.get('/shifts', ah(async (req, res) => {
    const { sevakName } = req.query;
    if (typeof sevakName !== 'string' || !sevakName) throw new HttpError(400, 'Pass sevakName.');
    const docs = await shifts
      .find({ sevakName }, { projection: { _id: 0, date: 1, slot: 1, available: 1 } })
      .toArray();
    res.json(docs);
  }));

  app.put('/shifts', ah(async (req, res) => {
    const body = req.body ?? {};
    const sevakName = requireText(body, 'sevakName', 100);
    if (typeof body.date !== 'string' || !/^\d{4}-\d{2}-\d{2}$/.test(body.date)) {
      throw new HttpError(400, 'Date must look like 2026-12-21.');
    }
    if (!SLOTS.includes(body.slot)) throw new HttpError(400, 'Slot must be morning or evening.');
    if (typeof body.available !== 'boolean') throw new HttpError(400, 'available must be true or false.');
    // Setting the same value twice is harmless, so this is safe to retry.
    await shifts.updateOne(
      { sevakName, date: body.date, slot: body.slot },
      { $set: { available: body.available, updatedAt: new Date() } },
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

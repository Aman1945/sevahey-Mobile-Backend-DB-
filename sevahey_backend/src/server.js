import 'dotenv/config';

import { createApp } from './app.js';
import { connect } from './db.js';

const {
  MONGODB_URI, DB_NAME = 'sevahey', PORT = '4000', MAX_PHOTO_MB = '8', AUTH_SECRET,
} = process.env;

if (!MONGODB_URI) {
  console.error('MONGODB_URI is missing. Copy .env.example to .env and fill it in.');
  process.exit(1);
}

if (!AUTH_SECRET || AUTH_SECRET.length < 32) {
  console.error('AUTH_SECRET is missing or shorter than 32 characters. Set it in .env.');
  process.exit(1);
}

const db = await connect(MONGODB_URI, DB_NAME);
const app = createApp(db, { maxPhotoMb: Number(MAX_PHOTO_MB), authSecret: AUTH_SECRET });

// 0.0.0.0 so a phone on the same Wi-Fi can reach it.
const server = app.listen(Number(PORT), '0.0.0.0', () => {
  console.log(`Sevahey API listening on http://localhost:${PORT}`);
});

async function shutdown() {
  server.close();
  await db.client.close();
  process.exit(0);
}
process.on('SIGINT', shutdown);
process.on('SIGTERM', shutdown);

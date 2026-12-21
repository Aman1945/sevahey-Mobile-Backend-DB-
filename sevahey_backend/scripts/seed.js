// Fills the database with realistic demo data: Public and Sevak accounts,
// sevas in every status, Sevak updates with photos, and shifts.
//
//   npm run seed
//
// WARNING: it first empties users, requests, updates, shifts and photos in
// DB_NAME, so run it only against a demo database.
import 'dotenv/config';
import { deflateSync } from 'node:zlib';

import { hashPassword } from '../src/auth.js';
import { connect } from '../src/db.js';

const { MONGODB_URI, DB_NAME = 'sevahey' } = process.env;
if (!MONGODB_URI) {
  console.error('MONGODB_URI is missing. Copy .env.example to .env and fill it in.');
  process.exit(1);
}

export const DEMO_PASSWORD = 'Seva@123';

// ------------------------------------------------------------------ people

const PUBLIC_USERS = [
  { loginId: 'public01', name: 'Rakesh Sharma', city: 'Pune', phone: '+91 90000 10001' },
  { loginId: 'public02', name: 'Lakshmi Iyer', city: 'Bengaluru', phone: '+91 90000 10002' },
  { loginId: 'public03', name: 'Hetal Patel', city: 'London, UK', phone: '+44 7700 900103' },
  { loginId: 'public04', name: 'Anil Gupta', city: 'New Delhi', phone: '+91 90000 10004' },
  { loginId: 'public05', name: 'Sravani Reddy', city: 'New Jersey, USA', phone: '+1 201 555 0105' },
  { loginId: 'public06', name: 'Kavita Mehta', city: 'Dubai, UAE', phone: '+971 50 555 0106' },
];

const SEVAKS = [
  { loginId: 'sevak01', name: 'Ravi Shankar Mishra', city: 'Varanasi', phone: '+91 90000 20001' },
  { loginId: 'sevak02', name: 'Ganesh Kulkarni', city: 'Mumbai', phone: '+91 90000 20002' },
  { loginId: 'sevak03', name: 'Venkatesh Rao', city: 'Tirupati', phone: '+91 90000 20003' },
  { loginId: 'sevak04', name: 'Mahesh Joshi', city: 'Ujjain', phone: '+91 90000 20004' },
  { loginId: 'sevak05', name: 'Deepak Bhatt', city: 'Haridwar', phone: '+91 90000 20005' },
];

const PLACES = {
  Varanasi: ['Kashi Vishwanath Temple, Varanasi', 'Sankat Mochan Hanuman Temple, Varanasi', 'Dashashwamedh Ghat, Varanasi'],
  Mumbai: ['Siddhivinayak Temple, Prabhadevi', 'Mahalaxmi Temple, Mumbai', 'Mumba Devi Temple, Mumbai'],
  Tirupati: ['Sri Venkateswara Temple, Tirumala', 'Sri Padmavathi Ammavari Temple, Tiruchanur'],
  Ujjain: ['Mahakaleshwar Jyotirlinga, Ujjain', 'Harsiddhi Temple, Ujjain'],
  Haridwar: ['Har Ki Pauri, Haridwar', 'Mansa Devi Temple, Haridwar'],
};

// ------------------------------------------------------------------ sevas
// day: days from today (negative = past). sevak: index into SEVAKS or null.

const SEVAS = [
  // completed
  { fam: 0, sevak: 0, day: -12, type: 'Abhishekam', place: 0, status: 'completed',
    notes: 'Names: Rakesh, Sunita, Aarav Sharma. Gotra: Bharadwaj. For Aarav\'s board exams.' },
  { fam: 1, sevak: 2, day: -9, type: 'Archana', place: 0, status: 'completed',
    notes: 'Names: Lakshmi and Subramanian Iyer. Nakshatra: Rohini. Thanksgiving for our new home.' },
  { fam: 2, sevak: 1, day: -7, type: 'Deepam (lamp)', place: 0, status: 'completed',
    notes: 'For my mother Jayaben Patel\'s 75th birthday. Please light 11 diyas if possible.' },
  { fam: 3, sevak: 3, day: -5, type: 'Prayer for health', place: 0, status: 'completed',
    notes: 'For my father Suresh Gupta, recovering after heart surgery. Bhasma aarti if possible.' },
  { fam: 4, sevak: 4, day: -4, type: 'Prayer for a departed soul', place: 0, status: 'completed',
    notes: 'For my grandmother Late Smt. Kamala Reddy. First death anniversary. Please do the Ganga deep daan.' },
  { fam: 5, sevak: 0, day: -3, type: 'Archana', place: 1, status: 'completed',
    notes: 'Names: Kavita, Nilesh and Riya Mehta. Hanuman Chalisa path for Riya\'s job interview.' },
  { fam: 0, sevak: 1, day: -2, type: 'Abhishekam', place: 1, status: 'completed',
    notes: 'Mahalaxmi abhishekam for our shop opening in Pune. Names: Rakesh and Sunita Sharma.' },

  // assigned (in progress / coming up)
  { fam: 1, sevak: 0, day: 0, type: 'Deepam (lamp)', place: 2, status: 'assigned',
    notes: 'Ganga aarti deep daan for the whole Iyer family. Evening aarti please.' },
  { fam: 3, sevak: 1, day: 1, type: 'Archana', place: 0, status: 'assigned',
    notes: 'Sankashti Chaturthi archana. Names: Anil, Meena, Kunal and Isha Gupta.' },
  { fam: 2, sevak: 2, day: 2, type: 'Abhishekam', place: 1, status: 'assigned',
    notes: 'For Hetal and Jignesh Patel\'s 10th wedding anniversary.' },
  { fam: 5, sevak: 3, day: 3, type: 'Prayer for health', place: 1, status: 'assigned',
    notes: 'For Nilesh Mehta, surgery scheduled next week. Gotra: Kashyap.' },
  { fam: 4, sevak: 4, day: 4, type: 'Archana', place: 1, status: 'assigned',
    notes: 'Names: Sravani, Kiran and baby Aadya Reddy. Aadya\'s first birthday.' },

  // looking for a Sevak
  { fam: 0, sevak: null, day: 3, type: 'Prayer for health', placeText: 'Kashi Vishwanath Temple, Varanasi',
    notes: 'For my mother-in-law Shanti Sharma, age 82. Rudrabhishek if possible.' },
  { fam: 1, sevak: null, day: 5, type: 'Archana', placeText: 'Sri Venkateswara Temple, Tirumala',
    notes: 'Archana in the name of Subramanian Iyer. Nakshatra: Uttara Phalguni.' },
  { fam: 2, sevak: null, day: 6, type: 'Deepam (lamp)', placeText: 'Har Ki Pauri, Haridwar',
    notes: 'Deep daan for Patel family. Please send a short video of the aarti if allowed.' },
  { fam: 3, sevak: null, day: 7, type: 'Abhishekam', placeText: 'Mahakaleshwar Jyotirlinga, Ujjain',
    notes: 'Shravan-style abhishekam with milk and bel patra. Names: Anil and Meena Gupta.' },
  { fam: 4, sevak: null, day: 8, type: 'Other', placeText: 'Siddhivinayak Temple, Prabhadevi',
    notes: 'Please offer 21 modaks and durva for Kiran Reddy\'s new job.' },
  { fam: 5, sevak: null, day: 10, type: 'Prayer for a departed soul', placeText: 'Dashashwamedh Ghat, Varanasi',
    notes: 'Shraddh prayer for Late Shri Harish Mehta. Tithi: Navami.' },
  { fam: 0, sevak: null, day: 12, type: 'Archana', placeText: 'Mansa Devi Temple, Haridwar',
    notes: 'Names: Aarav and Ananya Sharma. For their studies.' },
  { fam: 3, sevak: null, day: 14, type: 'Deepam (lamp)', placeText: 'Mumba Devi Temple, Mumbai',
    notes: 'Light a ghee lamp for the Gupta family\'s well-being.' },
];

// What the Sevak sent, per status. {p} = a photo.
const COMPLETED_UPDATES = [
  { text: 'Reached the temple. The queue is moving well, our turn should come in about 30 minutes.', p: false, seen: true },
  { text: 'Seva offered with all the names you gave. The pujari did the sankalp in your family\'s name.', p: true, seen: true },
  { text: 'Prasad collected. I will courier it to your address tomorrow. 🙏', p: true, seen: true },
];
const ASSIGNED_UPDATES = [
  { text: 'Namaste. I have spoken to the temple office and the slot is confirmed. I will reach 30 minutes early.', p: false },
  { text: 'Bought flowers, coconut and ghee for the seva this morning.', p: true },
];

// ------------------------------------------------------------------ photos
// Small generated PNGs (a temple at sunrise) so the app has real images
// without shipping any copyrighted pictures.

const CRC_TABLE = Array.from({ length: 256 }, (_, n) => {
  let c = n;
  for (let k = 0; k < 8; k++) c = c & 1 ? 0xedb88320 ^ (c >>> 1) : c >>> 1;
  return c >>> 0;
});
const crc32 = (buf) => {
  let c = 0xffffffff;
  for (const b of buf) c = CRC_TABLE[(c ^ b) & 0xff] ^ (c >>> 8);
  return (c ^ 0xffffffff) >>> 0;
};
function chunk(type, data) {
  const len = Buffer.alloc(4);
  len.writeUInt32BE(data.length);
  const td = Buffer.concat([Buffer.from(type), data]);
  const crc = Buffer.alloc(4);
  crc.writeUInt32BE(crc32(td));
  return Buffer.concat([len, td, crc]);
}

const PALETTES = [
  { top: [216, 114, 60], bottom: [247, 214, 191], sun: [255, 236, 170] }, // sunrise
  { top: [146, 68, 31], bottom: [240, 170, 110], sun: [255, 220, 140] },  // dusk
  { top: [70, 90, 140], bottom: [240, 190, 150], sun: [255, 245, 200] },  // early morning
  { top: [120, 60, 90], bottom: [250, 180, 120], sun: [255, 230, 160] },  // aarti evening
];

function makePhoto(seed) {
  const W = 640, H = 480;
  const pal = PALETTES[seed % PALETTES.length];
  const sunX = 160 + ((seed * 97) % 320), sunY = 150 + ((seed * 31) % 60), sunR = 46;
  const ground = 380;
  const cx = 320 + (((seed * 53) % 120) - 60);
  const raw = Buffer.alloc((W * 3 + 1) * H);
  const mix = (a, b, t) => Math.round(a + (b - a) * t);
  for (let y = 0; y < H; y++) {
    const row = y * (W * 3 + 1);
    raw[row] = 0;
    for (let x = 0; x < W; x++) {
      let c;
      const t = y / ground;
      const dx = x - cx;
      // temple: base block + shikhara (curved spire) + flag pole
      const base = y > 300 && y < ground && Math.abs(dx) < 110;
      const spireH = 300 - y;
      const spire = y <= 300 && y > 130 && Math.abs(dx) < 70 * Math.pow(spireH < 0 ? 0 : 1 - spireH / 170, 0.6);
      const pole = Math.abs(dx) < 2 && y > 100 && y <= 130;
      const flag = y > 100 && y < 116 && dx > 2 && dx < 30 - (y - 100);
      const door = base && Math.abs(dx) < 18 && y > 330;
      if (flag) c = [214, 80, 30];
      else if (door) c = [255, 190, 90];
      else if (base || spire || pole) c = [60, 30, 25];
      else if (y >= ground) {
        const g = (y - ground) / (H - ground);
        c = [mix(110, 60, g), mix(60, 35, g), mix(40, 25, g)];
      } else if ((x - sunX) ** 2 + (y - sunY) ** 2 < sunR ** 2) c = pal.sun;
      else c = [0, 1, 2].map((i) => mix(pal.top[i], pal.bottom[i], t));
      raw[row + 1 + x * 3] = c[0];
      raw[row + 2 + x * 3] = c[1];
      raw[row + 3 + x * 3] = c[2];
    }
  }
  const ihdr = Buffer.alloc(13);
  ihdr.writeUInt32BE(W, 0);
  ihdr.writeUInt32BE(H, 4);
  ihdr[8] = 8; ihdr[9] = 2; // 8-bit RGB
  return Buffer.concat([
    Buffer.from([137, 80, 78, 71, 13, 10, 26, 10]),
    chunk('IHDR', ihdr),
    chunk('IDAT', deflateSync(raw, { level: 9 })),
    chunk('IEND', Buffer.alloc(0)),
  ]);
}

function savePhoto(photos, buf, name) {
  return new Promise((resolve, reject) => {
    const up = photos.openUploadStream(name, { metadata: { contentType: 'image/png', seeded: true } });
    up.on('error', reject);
    up.on('finish', () => resolve(up.id));
    up.end(buf);
  });
}

// ------------------------------------------------------------------ run

const atDay = (day, hour) => {
  const d = new Date();
  d.setHours(hour, 0, 0, 0);
  d.setDate(d.getDate() + day);
  return d;
};
const ymd = (d) => `${d.getFullYear()}-${String(d.getMonth() + 1).padStart(2, '0')}-${String(d.getDate()).padStart(2, '0')}`;

const db = await connect(MONGODB_URI, DB_NAME);
try {
  console.log(`Seeding "${DB_NAME}"…`);
  await Promise.all([
    db.users.deleteMany({}),
    db.requests.deleteMany({}),
    db.updates.deleteMany({}),
    db.shifts.deleteMany({}),
    db.db.collection('photos.files').deleteMany({}),
    db.db.collection('photos.chunks').deleteMany({}),
  ]);

  const passwordHash = await hashPassword(DEMO_PASSWORD);
  const now = new Date();
  const mkUsers = (list, role) => list.map((u) => ({ ...u, role, passwordHash, createdAt: now }));
  const fam = mkUsers(PUBLIC_USERS, 'family');
  const sev = mkUsers(SEVAKS, 'sevak');
  const ins = await db.users.insertMany([...fam, ...sev]);
  [...fam, ...sev].forEach((u, i) => { u._id = ins.insertedIds[i]; });

  let photoSeed = 1;
  let updateCount = 0;
  let photoCount = 0;
  for (const [i, s] of SEVAS.entries()) {
    const f = fam[s.fam];
    const sk = s.sevak == null ? null : sev[s.sevak];
    const status = s.status ?? 'requested';
    const date = atDay(s.day, 7 + (i % 3) * 4);
    const doc = {
      idempotencyKey: `seed-request-${i}`,
      familyId: f._id.toHexString(),
      familyName: f.name,
      sevaType: s.type,
      place: s.placeText ?? PLACES[sk.city][s.place],
      notes: s.notes,
      date,
      status,
      sevakId: sk ? sk._id.toHexString() : null,
      sevakName: sk ? sk.name : null,
      createdAt: atDay(Math.min(s.day, 0) - 4, 10),
      ...(sk && { assignedAt: atDay(Math.min(s.day, 0) - 3, 9) }),
      ...(status === 'completed' && { completedAt: atDay(s.day, 12) }),
    };
    const { insertedId: requestId } = await db.requests.insertOne(doc);

    const plan = status === 'completed' ? COMPLETED_UPDATES
      : status === 'assigned' ? ASSIGNED_UPDATES.slice(0, s.day <= 1 ? 2 : 1)
        : [];
    for (const [j, u] of plan.entries()) {
      const photoId = u.p ? await savePhoto(db.photos, makePhoto(photoSeed++), `seed-${i}-${j}.png`) : null;
      if (photoId) photoCount++;
      const createdAt = status === 'completed'
        ? new Date(date.getTime() + j * 45 * 60 * 1000)
        : atDay(-1, 9 + j * 6);
      // Assigned sevas: the newest update is still unread by the family.
      const seen = u.seen ?? j < plan.length - 1;
      await db.updates.insertOne({
        idempotencyKey: `seed-update-${i}-${j}`,
        requestId,
        text: u.text,
        photoId,
        createdAt,
        seenByFamily: seen,
        seenAt: seen ? new Date(createdAt.getTime() + 20 * 60 * 1000) : null,
      });
      updateCount++;
    }
  }

  // Shifts: next 7 days, a believable pattern per Sevak.
  const shifts = [];
  for (const [k, s] of sev.entries()) {
    for (let d = 0; d < 7; d++) {
      const date = ymd(atDay(d, 12));
      for (const slot of ['morning', 'evening']) {
        const available = (d + k + (slot === 'evening' ? 1 : 0)) % 3 !== 0;
        shifts.push({ sevakId: s._id.toHexString(), sevakName: s.name, date, slot, available, updatedAt: now });
      }
    }
  }
  await db.shifts.insertMany(shifts);

  console.log(`  ${fam.length} Public accounts, ${sev.length} Sevak accounts`);
  console.log(`  ${SEVAS.length} sevas, ${updateCount} updates (${photoCount} photos), ${shifts.length} shift slots`);
  console.log('\nDemo logins (password for all: ' + DEMO_PASSWORD + ')');
  console.log('  Public: ' + fam.map((u) => `${u.loginId} (${u.name})`).join(', '));
  console.log('  Sevak:  ' + sev.map((u) => `${u.loginId} (${u.name}, ${u.city})`).join(', '));
} finally {
  await db.client.close();
}

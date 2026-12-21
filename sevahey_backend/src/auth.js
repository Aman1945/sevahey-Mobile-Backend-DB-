// Passwords and sign-in tokens, using only node:crypto (no extra packages).
import { createHmac, randomBytes, scrypt as scryptCb, timingSafeEqual } from 'node:crypto';
import { promisify } from 'node:util';

const scrypt = promisify(scryptCb);

export const ROLES = ['family', 'sevak'];
const TOKEN_DAYS = 30;

/** Returns "scrypt$<salt>$<hash>" so the format can change later. */
export async function hashPassword(password) {
  const salt = randomBytes(16).toString('base64url');
  const hash = await scrypt(password, salt, 32);
  return `scrypt$${salt}$${hash.toString('base64url')}`;
}

export async function verifyPassword(password, stored) {
  const [algo, salt, hash] = String(stored ?? '').split('$');
  if (algo !== 'scrypt' || !salt || !hash) return false;
  const expected = Buffer.from(hash, 'base64url');
  const actual = await scrypt(password, salt, expected.length);
  return timingSafeEqual(expected, actual);
}

const b64 = (s) => Buffer.from(s).toString('base64url');

/**
 * A small signed token: base64url(payload).base64url(hmac). Stateless, so the
 * server needs no sessions table; it expires after TOKEN_DAYS.
 */
export function signToken(user, secret) {
  const payload = b64(JSON.stringify({
    uid: user._id.toHexString(),
    role: user.role,
    name: user.name,
    exp: Date.now() + TOKEN_DAYS * 24 * 60 * 60 * 1000,
  }));
  const sig = createHmac('sha256', secret).update(payload).digest('base64url');
  return `${payload}.${sig}`;
}

/** Returns the payload, or null if the token is missing, forged or expired. */
export function verifyToken(token, secret) {
  if (typeof token !== 'string') return null;
  const [payload, sig] = token.split('.');
  if (!payload || !sig) return null;
  const expected = createHmac('sha256', secret).update(payload).digest();
  const given = Buffer.from(sig, 'base64url');
  if (given.length !== expected.length || !timingSafeEqual(given, expected)) return null;
  try {
    const data = JSON.parse(Buffer.from(payload, 'base64url').toString());
    if (typeof data.exp !== 'number' || data.exp < Date.now()) return null;
    if (!ROLES.includes(data.role)) return null;
    return data;
  } catch {
    return null;
  }
}

export const toUser = (d) => ({
  id: d._id.toHexString(),
  loginId: d.loginId,
  name: d.name,
  role: d.role,
  phone: d.phone ?? '',
  city: d.city ?? '',
});

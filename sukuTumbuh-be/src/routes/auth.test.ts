import assert from 'node:assert/strict';
import { spawnSync } from 'node:child_process';
import { createHash } from 'node:crypto';
import { readFileSync, readdirSync } from 'node:fs';
import { after, before, beforeEach, describe, it, type TestContext } from 'node:test';
import { fileURLToPath } from 'node:url';

import { PGlite } from '@electric-sql/pglite';
import { drizzle } from 'drizzle-orm/pglite';

import * as schema from '../db/schema.js';
import type { SavingsBatchRunner, SavingsStatement } from '../db/runner.js';
import { createApp } from '../index.js';
import { AuthError, type AppDb, type VerifiedFirebaseToken } from '../middleware/auth.js';
import {
  PASSWORD_RESET_IGNORE_NOTE,
  type PasswordResetEmailMessage,
  type PasswordResetMailer,
  type SmtpTransportConfig,
  type SmtpTransporter,
  createSmtpPasswordResetMailer,
} from '../services/password-reset-mailer.js';
import {
  PASSWORD_RESET_NEUTRAL_MESSAGE,
  PASSWORD_RESET_RATE_LIMIT_MESSAGE,
  type PasswordResetLinkGenerator,
  createFirebasePasswordResetLinkGenerator,
  extractClientIp,
} from '../services/password-reset.js';

const DRIZZLE_DIR = fileURLToPath(new URL('../../drizzle/', import.meta.url));
const BACKEND_ROOT = fileURLToPath(new URL('../..', import.meta.url));
const ENDPOINT = '/api/auth/forgot-password';
const FAKE_LINK =
  'https://contoh.invalid/reset?mode=resetPassword&oobCode=abc123&lang=id';
const OOB_ASSERT_MESSAGE =
  'INTERNAL ASSERT FAILED: Unable to create the email action link';
const TOKEN_A = 'token-user-a';
const CLAIMS: Record<string, VerifiedFirebaseToken> = {
  [TOKEN_A]: { uid: 'user-a', email: 'a@example.com', name: 'User A' },
};

class FakeLinkGenerator implements PasswordResetLinkGenerator {
  calls: string[] = [];
  errorToThrow: unknown = null;
  link: string = FAKE_LINK;
  onEmail?: (email: string) => unknown;

  async createResetLink(email: string): Promise<string> {
    this.calls.push(email);
    if (this.onEmail) {
      const custom = this.onEmail(email);
      if (custom !== undefined) throw custom;
    }
    if (this.errorToThrow !== null) throw this.errorToThrow;
    return this.link;
  }
}

class FakeMailer implements PasswordResetMailer {
  calls: PasswordResetEmailMessage[] = [];
  errorToThrow: unknown = null;

  async sendPasswordResetEmail(input: PasswordResetEmailMessage): Promise<void> {
    this.calls.push(input);
    if (this.errorToThrow !== null) throw this.errorToThrow;
  }
}

let client: PGlite;
let db: AppDb;
let runner: SavingsBatchRunner;

function sha256Hex(value: string): string {
  return createHash('sha256').update(value, 'utf8').digest('hex');
}

before(async () => {
  client = new PGlite();
  const files = readdirSync(DRIZZLE_DIR)
    .filter((file) => /^\d{4}_.*\.sql$/.test(file))
    .sort();

  for (const file of files) {
    const sql = readFileSync(
      fileURLToPath(new URL(`../../drizzle/${file}`, import.meta.url)),
      'utf8',
    );
    for (const statement of sql.split('--> statement-breakpoint')) {
      const trimmed = statement.trim();
      if (trimmed) await client.exec(trimmed);
    }
  }

  db = drizzle(client, { schema }) as unknown as AppDb;
  runner = {
    async batch(statements: readonly SavingsStatement[]) {
      const results: unknown[][] = [];
      await client.transaction(async (tx) => {
        for (const statement of statements) {
          const result = await tx.query(statement.sql, statement.params as unknown[]);
          results.push(result.rows);
        }
      });
      return results;
    },
  };
});

after(async () => {
  await client.close();
});

beforeEach(async () => {
  await client.exec('TRUNCATE TABLE password_reset_attempts');
});

function makeApp(
  linkGenerator: PasswordResetLinkGenerator,
  mailer: PasswordResetMailer,
) {
  return createApp({
    verifyToken: async (token) => {
      const claims = CLAIMS[token];
      if (!claims) throw new AuthError();
      return claims;
    },
    getDb: async () => db,
    getSavingsBatchRunner: async () => runner,
    passwordResetLinkGenerator: linkGenerator,
    passwordResetMailer: mailer,
  });
}

type TestApp = ReturnType<typeof createApp>;

async function postForgot(
  app: TestApp,
  body: unknown,
  options?: { ip?: string; rawBody?: string },
): Promise<Response> {
  const headers: Record<string, string> = { 'Content-Type': 'application/json' };
  if (options?.ip) headers['x-forwarded-for'] = options.ip;
  return app.request(ENDPOINT, {
    method: 'POST',
    headers,
    body: options?.rawBody ?? JSON.stringify(body),
  });
}

async function asJson<T>(res: Response): Promise<T> {
  return (await res.json()) as T;
}

async function countAttempts(): Promise<number> {
  const result = await client.query<{ count: string }>(
    'SELECT COUNT(*)::text AS count FROM password_reset_attempts',
  );
  return Number(result.rows[0].count);
}

async function ageAllRowsBy(intervalLiteral: string): Promise<void> {
  await client.exec(
    `UPDATE password_reset_attempts SET created_at = created_at - interval '${intervalLiteral}'`,
  );
}

async function insertFixtures(
  rows: ReadonlyArray<{ emailHash: string; ipHash: string; ageMinutes: number }>,
): Promise<void> {
  if (rows.length === 0) return;
  const values: string[] = [];
  const params: unknown[] = [];
  for (const row of rows) {
    values.push(`($${params.length + 1}, $${params.length + 2}, now() - ($${params.length + 3}::int * interval '1 minute'))`);
    params.push(row.emailHash, row.ipHash, row.ageMinutes);
  }
  await client.query(
    `INSERT INTO password_reset_attempts (email_hash, ip_hash, created_at) VALUES ${values.join(', ')}`,
    params,
  );
}

function captureConsoleError(t: TestContext) {
  return t.mock.method(console, 'error', () => {});
}

describe('POST /api/auth/forgot-password — sukses & isi email', () => {
  it('email terdaftar: 200 netral tanpa auth, trim+lowercase, template lengkap sesuai palet & P4b-2, tanpa gambar', async () => {
    assert.equal(
      PASSWORD_RESET_IGNORE_NOTE,
      'Jika bukan kamu yang meminta, abaikan email ini. Kata sandimu tidak berubah.',
    );

    const linkGen = new FakeLinkGenerator();
    const mailer = new FakeMailer();
    const app = makeApp(linkGen, mailer);

    const res = await postForgot(app, { email: '  User@Example.COM  ' }, { ip: '203.0.113.10' });
    assert.equal(res.status, 200);
    const body = await asJson<Record<string, unknown>>(res);
    assert.deepEqual(body, {
      message: 'Jika email terdaftar, tautan sudah dikirim. Cek Kotak Masuk, lalu folder Spam.',
    });
    assert.equal(body.message, PASSWORD_RESET_NEUTRAL_MESSAGE);

    assert.deepEqual(linkGen.calls, ['user@example.com']);
    assert.equal(mailer.calls.length, 1);
    const sent = mailer.calls[0];
    assert.equal(sent.to, 'user@example.com');
    assert.equal(sent.subject, 'Atur ulang kata sandi SukuTumbuh');

    for (const color of ['#F7F2E7', '#FFFDF9', '#3B281E', '#1B4D2E']) {
      assert.ok(sent.html.includes(color), `HTML memuat warna ${color}`);
    }
    assert.ok(sent.html.includes('>Buat kata sandi baru</a>'));
    assert.ok(!sent.html.includes('tautan cadangan'));
    assert.ok(!sent.html.includes('salin dan buka'));
    assert.ok(sent.html.includes('Jika bukan kamu yang meminta, abaikan email ini. Kata sandimu tidak berubah.'));
    assert.ok(sent.html.includes('SukuTumbuh - aplikasi pencatat keuangan'));

    const escapedLink = FAKE_LINK.replace(/&/g, '&amp;');
    assert.ok(sent.html.includes(`href="${escapedLink}"`));
    assert.ok(!sent.html.includes(`href="${FAKE_LINK}"`));
    assert.equal(sent.html.match(new RegExp(escapedLink.replace(/[.*+?^${}()|[\]\\]/g, '\\$&'), 'g'))?.length ?? 0, 1);
    assert.ok(!sent.html.toLowerCase().includes('<img'));
    assert.ok(!sent.html.includes('src="http'));

    assert.ok(sent.text.includes(FAKE_LINK));
    assert.ok(sent.text.includes('Buat kata sandi baru'));
    assert.ok(!sent.text.includes('tautan cadangan'));
    assert.ok(!sent.text.includes('salin dan buka'));
    assert.equal(sent.text.split(FAKE_LINK).length - 1, 1);
    assert.ok(sent.text.includes(PASSWORD_RESET_IGNORE_NOTE));
    assert.ok(sent.text.includes('SukuTumbuh - aplikasi pencatat keuangan'));

    assert.equal(await countAttempts(), 1);
    const stored = await client.query<{ email_hash: string; ip_hash: string }>(
      'SELECT email_hash, ip_hash FROM password_reset_attempts',
    );
    assert.equal(stored.rows[0].email_hash, sha256Hex('user@example.com'));
    assert.equal(stored.rows[0].ip_hash, sha256Hex('203.0.113.10'));
    assert.match(stored.rows[0].email_hash, /^[0-9a-f]{64}$/);
    assert.match(stored.rows[0].ip_hash, /^[0-9a-f]{64}$/);
    assert.ok(!stored.rows[0].email_hash.includes('@'));
  });

  it('ekstraksi IP: IP pertama x-forwarded-for, fallback x-real-ip, fallback unknown yang ikut di-hash', async () => {
    assert.equal(
      extractClientIp(new Headers({ 'x-forwarded-for': '198.51.100.7, 10.0.0.1', 'x-real-ip': '10.9.9.9' })),
      '198.51.100.7',
    );
    assert.equal(
      extractClientIp(new Headers({ 'x-forwarded-for': '  ', 'x-real-ip': '198.51.100.8' })),
      '198.51.100.8',
    );
    assert.equal(extractClientIp(new Headers()), 'unknown');

    const app = makeApp(new FakeLinkGenerator(), new FakeMailer());
    const res = await postForgot(app, { email: 'noip@example.com' });
    assert.equal(res.status, 200);
    const stored = await client.query<{ ip_hash: string }>('SELECT ip_hash FROM password_reset_attempts');
    assert.equal(stored.rows[0].ip_hash, sha256Hex('unknown'));
    assert.notEqual(stored.rows[0].ip_hash, 'unknown');
  });

  it('factory SMTP default: lazy load nodemailer, host/port/secure benar, from "SukuTumbuh", tanpa jaringan', async () => {
    const transportConfigs: SmtpTransportConfig[] = [];
    const sentMails: Array<Record<string, unknown>> = [];
    let loadCount = 0;

    const fakeTransporter: SmtpTransporter = {
      async sendMail(message) {
        sentMails.push(message as unknown as Record<string, unknown>);
        return { messageId: 'fake' };
      },
    };

    const mailer = createSmtpPasswordResetMailer({
      env: { SMTP_USER: 'pengirim@example.com', SMTP_PASS: 'dummy-smtp-secret' },
      loadCreateTransport: async () => {
        loadCount++;
        return (config) => {
          transportConfigs.push(config);
          return fakeTransporter;
        };
      },
    });

    assert.equal(loadCount, 0, 'nodemailer tidak dimuat saat factory dibuat');

    const content = buildContentForTest('https://contoh.invalid/a?x=1&y=2');
    await mailer.sendPasswordResetEmail({ to: 'tujuan@example.com', ...content });
    await mailer.sendPasswordResetEmail({ to: 'tujuan2@example.com', ...content });

    assert.equal(loadCount, 1, 'transporter dibuat lazy dan di-cache');
    assert.deepEqual(transportConfigs, [
      {
        host: 'smtp.gmail.com',
        port: 465,
        secure: true,
        auth: { user: 'pengirim@example.com', pass: 'dummy-smtp-secret' },
      },
    ]);
    assert.equal(sentMails.length, 2);
    assert.equal(sentMails[0].from, '"SukuTumbuh" <pengirim@example.com>');
    assert.equal(sentMails[0].to, 'tujuan@example.com');
    assert.equal(sentMails[0].subject, content.subject);
    assert.equal(sentMails[0].text, content.text);
    assert.equal(sentMails[0].html, content.html);
  });

  it('factory Firebase link generator: lazy, private key \\n diganti newline, hanya generatePasswordResetLink', async () => {
    let loadCount = 0;
    let initCount = 0;
    let capturedPrivateKey = '';
    const linkCalls: string[] = [];

    const generator = createFirebasePasswordResetLinkGenerator({
      env: {
        FIREBASE_PROJECT_ID: 'proj-dummy',
        FIREBASE_CLIENT_EMAIL: 'sa@proj-dummy.iam.gserviceaccount.com',
        FIREBASE_PRIVATE_KEY: '-----BEGIN PRIVATE KEY-----\\nabc\\ndef\\n-----END PRIVATE KEY-----',
      },
      loadFirebase: async () => {
        loadCount++;
        return {
          getApps: () => [],
          initializeApp: (options) => {
            initCount++;
            assert.ok(options.credential, 'credential dari cert() dipakai');
            return { appName: 'dummy' };
          },
          cert: (serviceAccount) => {
            capturedPrivateKey = serviceAccount.privateKey;
            assert.equal(serviceAccount.projectId, 'proj-dummy');
            assert.equal(serviceAccount.clientEmail, 'sa@proj-dummy.iam.gserviceaccount.com');
            return { fakeCredential: true };
          },
          getAuth: () => ({
            generatePasswordResetLink: async (email: string) => {
              linkCalls.push(email);
              return FAKE_LINK;
            },
          }),
        };
      },
    });

    assert.equal(loadCount, 0, 'firebase-admin tidak dimuat saat factory dibuat');

    const first = await generator.createResetLink('user@example.com');
    const second = await generator.createResetLink('kedua@example.com');

    assert.equal(first, FAKE_LINK);
    assert.equal(second, FAKE_LINK);
    assert.equal(loadCount, 1);
    assert.equal(initCount, 1);
    assert.equal(capturedPrivateKey, '-----BEGIN PRIVATE KEY-----\nabc\ndef\n-----END PRIVATE KEY-----');
    assert.deepEqual(linkCalls, ['user@example.com', 'kedua@example.com']);
  });
});

function buildContentForTest(link: string) {
  return {
    subject: 'Atur ulang kata sandi SukuTumbuh',
    text: `Buat kata sandi baru\n${link}`,
    html: `<a href="${link.replace(/&/g, '&amp;')}">Buat kata sandi baru</a>`,
  };
}

describe('POST /api/auth/forgot-password — anti-enumeration', () => {
  it('respons 200 dan body identik persis untuk sukses, email-not-found, user-not-found, OOB assert, user-disabled', async (t) => {
    const errorSpy = captureConsoleError(t);

    const successLink = new FakeLinkGenerator();
    const successMailer = new FakeMailer();
    const successRes = await postForgot(
      makeApp(successLink, successMailer),
      { email: 'ada@example.com' },
      { ip: '192.0.2.1' },
    );
    assert.equal(successRes.status, 200);
    const successBody = await asJson<Record<string, unknown>>(successRes);
    assert.equal(successMailer.calls.length, 1);

    const cases: Array<{ label: string; error: unknown; email: string }> = [
      {
        label: 'auth/email-not-found',
        error: { code: 'auth/email-not-found', message: 'There is no user record corresponding to the provided email.' },
        email: 'ghost1@example.com',
      },
      {
        label: 'auth/user-not-found',
        error: { code: 'auth/user-not-found', message: 'No user found' },
        email: 'ghost2@example.com',
      },
      {
        label: 'email enumeration protection OOB assert',
        error: { code: 'auth/internal-error', message: OOB_ASSERT_MESSAGE },
        email: 'ghost3@example.com',
      },
      {
        label: 'auth/user-disabled (P4a-A)',
        error: { code: 'auth/user-disabled', message: 'The user account has been disabled' },
        email: 'disabled@example.com',
      },
    ];

    for (const [index, item] of cases.entries()) {
      const linkGen = new FakeLinkGenerator();
      linkGen.errorToThrow = item.error;
      const mailer = new FakeMailer();
      const res = await postForgot(
        makeApp(linkGen, mailer),
        { email: item.email },
        { ip: `192.0.2.${index + 2}` },
      );
      assert.equal(res.status, 200, `${item.label} harus 200`);
      const body = await asJson<Record<string, unknown>>(res);
      assert.deepEqual(body, successBody, `${item.label} body harus identik dengan sukses`);
      assert.equal(mailer.calls.length, 0, `${item.label} tidak mengirim email SMTP`);
      assert.equal(linkGen.calls.length, 1);
    }

    assert.equal(errorSpy.mock.callCount(), 0, 'kasus netral tidak menulis console.error');
    assert.equal(await countAttempts(), 5, 'semua percobaan yang lolos ikut dihitung rate limit');
  });
});

describe('POST /api/auth/forgot-password — validasi input (400)', () => {
  it('email invalid, field hilang/salah tipe, field tambahan, JSON rusak, dan panjang >254 ditolak 400 tanpa efek samping', async (t) => {
    const errorSpy = captureConsoleError(t);
    const linkGen = new FakeLinkGenerator();
    const mailer = new FakeMailer();
    const app = makeApp(linkGen, mailer);

    const requests: Array<() => Promise<Response>> = [
      () => postForgot(app, { email: 'bukan-email' }, { ip: '10.10.0.1' }),
      () => postForgot(app, { email: '' }, { ip: '10.10.0.2' }),
      () => postForgot(app, { email: '   ' }, { ip: '10.10.0.3' }),
      () => postForgot(app, {}, { ip: '10.10.0.4' }),
      () => postForgot(app, { email: 123 }, { ip: '10.10.0.5' }),
      () => postForgot(app, { email: null }, { ip: '10.10.0.6' }),
      () => postForgot(app, { email: 'a@b.com', extra: 'x' }, { ip: '10.10.0.7' }),
      () => postForgot(app, { email: `${'a'.repeat(250)}@example.com` }, { ip: '10.10.0.8' }),
      () => postForgot(app, null, { rawBody: '{"email":', ip: '10.10.0.9' }),
      () => postForgot(app, null, { rawBody: '[]', ip: '10.10.0.10' }),
      () => postForgot(app, null, { rawBody: 'null', ip: '10.10.0.11' }),
    ];

    for (const send of requests) {
      const res = await send();
      assert.equal(res.status, 400);
      const body = await asJson<Record<string, unknown>>(res);
      assert.deepEqual(body, { error: 'Invalid email or request body' });
      assert.ok(!JSON.stringify(body).includes('bukan-email'));
    }

    assert.equal(linkGen.calls.length, 0);
    assert.equal(mailer.calls.length, 0);
    assert.equal(await countAttempts(), 0);
    assert.equal(errorSpy.mock.callCount(), 0);
  });
});

describe('POST /api/auth/forgot-password — rate limit di Neon', () => {
  it('batas jeda 60 detik per email: end-to-end, berlaku sama untuk email terdaftar/tidak, reset setelah 60 dtk, 429 tidak menambah baris', async () => {
    const linkGen = new FakeLinkGenerator();
    linkGen.onEmail = (email) =>
      email === 'ghost@example.com' ? { code: 'auth/email-not-found' } : undefined;
    const mailer = new FakeMailer();
    const app = makeApp(linkGen, mailer);

    // Email terdaftar
    const first = await postForgot(app, { email: 'User@Example.com' }, { ip: '10.0.1.1' });
    assert.equal(first.status, 200);

    for (let i = 0; i < 3; i++) {
      const limited = await postForgot(app, { email: ' user@example.com ' }, { ip: `10.0.1.${i + 2}` });
      assert.equal(limited.status, 429);
      const body = await asJson<{ error: string; retryAfter: number }>(limited);
      assert.equal(body.error, PASSWORD_RESET_RATE_LIMIT_MESSAGE);
      assert.equal(typeof body.retryAfter, 'number');
      assert.ok(body.retryAfter >= 1 && body.retryAfter <= 60);
      assert.equal(limited.headers.get('retry-after'), String(body.retryAfter));
    }

    assert.equal(linkGen.calls.length, 1, 'request 429 tidak memanggil pembuat link');
    assert.equal(mailer.calls.length, 1, 'request 429 tidak memanggil SMTP');
    assert.equal(await countAttempts(), 1, 'request 429 tidak memperpanjang blokir / menambah baris');

    // Email tidak terdaftar pun terkena aturan 429 yang sama
    const ghostFirst = await postForgot(app, { email: 'ghost@example.com' }, { ip: '10.0.1.20' });
    assert.equal(ghostFirst.status, 200);
    assert.equal(ghostFirst.headers.get('content-type')?.includes('application/json'), true);

    const ghostSecond = await postForgot(app, { email: 'ghost@example.com' }, { ip: '10.0.1.21' });
    assert.equal(ghostSecond.status, 429);
    const ghostBody = await asJson<Record<string, unknown>>(ghostSecond);
    assert.deepEqual(Object.keys(ghostBody).sort(), ['error', 'retryAfter']);
    assert.equal(ghostBody.error, PASSWORD_RESET_RATE_LIMIT_MESSAGE);
    assert.equal(typeof ghostBody.retryAfter, 'number');

    // Setelah 61 detik, email terdaftar boleh mengirim lagi
    await client.query(
      `UPDATE password_reset_attempts SET created_at = created_at - interval '61 seconds' WHERE email_hash = $1`,
      [sha256Hex('user@example.com')],
    );
    const afterCooldown = await postForgot(app, { email: 'user@example.com' }, { ip: '10.0.1.30' });
    assert.equal(afterCooldown.status, 200);
    assert.equal(mailer.calls.length, 2);
  });

  it('batas maks 5 per jam per email (terisolasi dari cooldown 60 dtk dan batas IP)', async () => {
    const linkGen = new FakeLinkGenerator();
    const mailer = new FakeMailer();
    const app = makeApp(linkGen, mailer);

    for (let i = 1; i <= 5; i++) {
      const res = await postForgot(app, { email: 'lim5@example.com' }, { ip: `10.1.1.${i}` });
      assert.equal(res.status, 200, `kirim ke-${i} harus 200`);
      await ageAllRowsBy('61 seconds');
    }

    const sixth = await postForgot(app, { email: 'lim5@example.com' }, { ip: '10.1.1.99' });
    assert.equal(sixth.status, 429);
    const body = await asJson<{ retryAfter: number }>(sixth);
    assert.ok(body.retryAfter > 3000 && body.retryAfter <= 3600, `retryAfter wajar: ${body.retryAfter}`);
    assert.equal(linkGen.calls.length, 5);
    assert.equal(mailer.calls.length, 5);

    // Setelah baris terlama keluar dari jendela 1 jam, user bisa kirim lagi walau 4 baris lain masih di jendela
    await client.exec(`
      UPDATE password_reset_attempts
      SET created_at = now() - interval '61 minutes'
      WHERE id = (SELECT id FROM password_reset_attempts ORDER BY created_at ASC LIMIT 1)
    `);
    const seventh = await postForgot(app, { email: 'lim5@example.com' }, { ip: '10.1.1.100' });
    assert.equal(seventh.status, 200);
    assert.equal(mailer.calls.length, 6);
  });

  it('batas maks 10 per jam per IP: lintas email berbeda kena 429, IP lain tetap bisa', async () => {
    const ipHash = sha256Hex('198.51.100.77');
    await insertFixtures(
      Array.from({ length: 10 }, (_, i) => ({
        emailHash: sha256Hex(`orang${i}@example.com`),
        ipHash,
        ageMinutes: 20,
      })),
    );

    const linkGen = new FakeLinkGenerator();
    const mailer = new FakeMailer();
    const app = makeApp(linkGen, mailer);

    const limited = await postForgot(
      app,
      { email: 'baru11@example.com' },
      { ip: '198.51.100.77, 10.0.0.1' },
    );
    assert.equal(limited.status, 429);
    const body = await asJson<{ retryAfter: number }>(limited);
    assert.ok(body.retryAfter > 2300 && body.retryAfter <= 2400, `retryAfter wajar: ${body.retryAfter}`);
    assert.equal(linkGen.calls.length, 0);
    assert.equal(mailer.calls.length, 0);

    const otherIp = await postForgot(app, { email: 'baru11@example.com' }, { ip: '198.51.100.78' });
    assert.equal(otherIp.status, 200);
    assert.equal(mailer.calls.length, 1);
  });

  it('batas total maks 100 per hari: lintas email dan IP kena 429, kembali normal setelah jendela 24 jam lewat', async () => {
    await insertFixtures(
      Array.from({ length: 100 }, (_, i) => ({
        emailHash: sha256Hex(`global${i}@example.com`),
        ipHash: sha256Hex(`ip-global-${i}`),
        ageMinutes: 120,
      })),
    );

    const linkGen = new FakeLinkGenerator();
    const mailer = new FakeMailer();
    const app = makeApp(linkGen, mailer);

    const limited = await postForgot(
      app,
      { email: 'baru-global@example.com' },
      { ip: '203.0.113.250' },
    );
    assert.equal(limited.status, 429);
    const body = await asJson<{ retryAfter: number }>(limited);
    assert.ok(body.retryAfter > 78000 && body.retryAfter <= 79200, `retryAfter wajar: ${body.retryAfter}`);
    assert.equal(linkGen.calls.length, 0);
    assert.equal(mailer.calls.length, 0);

    await ageAllRowsBy('23 hours');
    const nextDay = await postForgot(
      app,
      { email: 'baru-global@example.com' },
      { ip: '203.0.113.250' },
    );
    assert.equal(nextDay.status, 200);
    assert.equal(mailer.calls.length, 1);
  });

  it('request paralel untuk email sama: hanya 1 yang lolos dan tepat 1 baris tersimpan', async () => {
    const linkGen = new FakeLinkGenerator();
    const mailer = new FakeMailer();
    const app = makeApp(linkGen, mailer);

    const results = await Promise.all(
      Array.from({ length: 5 }, (_, i) =>
        postForgot(app, { email: 'race@example.com' }, { ip: `10.5.5.${i + 1}` }),
      ),
    );
    const statuses = results.map((r) => r.status).sort();
    assert.deepEqual(statuses, [200, 429, 429, 429, 429]);
    assert.equal(await countAttempts(), 1);
    assert.equal(mailer.calls.length, 1);
  });
});

describe('POST /api/auth/forgot-password — kegagalan 500, log aman 1 baris, isolasi modul', () => {
  it('SMTP gagal (EAUTH): 500 generik, tepat 1 baris log berisi fixed text + stage=smtp + code=EAUTH tanpa data sensitif', async (t) => {
    const linkGen = new FakeLinkGenerator();
    const mailer = new FakeMailer();
    mailer.errorToThrow = Object.assign(
      new Error(
        `535-5.7.8 Username and Password not accepted for target@example.com secret-pass-123 link=${FAKE_LINK}`,
      ),
      { code: 'EAUTH' },
    );
    const errorSpy = captureConsoleError(t);
    const app = makeApp(linkGen, mailer);

    const res = await postForgot(app, { email: 'target@example.com' }, { ip: '203.0.113.200' });
    assert.equal(res.status, 500);
    const body = await asJson<Record<string, unknown>>(res);
    assert.deepEqual(body, { error: 'Internal Server Error' });

    assert.equal(errorSpy.mock.callCount(), 1, 'hanya satu panggilan console.error');
    const args = errorSpy.mock.calls[0].arguments as unknown[];
    assert.equal(args.length, 1, 'hanya satu argumen string, bukan objek error');
    assert.equal(typeof args[0], 'string');
    const line = args[0] as string;
    assert.equal(line, '[password-reset] gagal stage=smtp code=EAUTH');
    assert.ok(!line.includes('\n'));
    assert.ok(!line.includes('target@example.com'));
    assert.ok(!line.includes('secret-pass-123'));
    assert.ok(!line.includes('oobCode'));
  });

  it('SMTP gagal tanpa err.code: log code=UNKNOWN dan tidak mencetak message', async (t) => {
    const mailer = new FakeMailer();
    mailer.errorToThrow = new Error('connect ECONNREFUSED untuk nobody@example.com rahasia-dong');
    const errorSpy = captureConsoleError(t);

    const res = await postForgot(makeApp(new FakeLinkGenerator(), mailer), { email: 'nobody@example.com' });
    assert.equal(res.status, 500);
    assert.deepEqual(await asJson(res), { error: 'Internal Server Error' });
    assert.equal(errorSpy.mock.callCount(), 1);
    assert.equal(errorSpy.mock.calls[0].arguments[0], '[password-reset] gagal stage=smtp code=UNKNOWN');
  });

  it('kode error berisi newline disanitasi menjadi UNKNOWN agar log selalu satu baris', async (t) => {
    const mailer = new FakeMailer();
    mailer.errorToThrow = { code: 'EAUTH\nforged line user@example.com' };
    const errorSpy = captureConsoleError(t);

    const res = await postForgot(makeApp(new FakeLinkGenerator(), mailer), { email: 'user@example.com' });
    assert.equal(res.status, 500);
    assert.equal(errorSpy.mock.callCount(), 1);
    const line = String(errorSpy.mock.calls[0].arguments[0]);
    assert.equal(line, '[password-reset] gagal stage=smtp code=UNKNOWN');
    assert.ok(!line.includes('\n'));
  });

  it('env link & env SMTP kurang (config stage): 500 generik dan log stage=config code=MISSING_ENV', async (t) => {
    const linkConfigGen = createFirebasePasswordResetLinkGenerator({
      env: {},
      loadFirebase: async () => {
        throw new Error('loader tidak boleh dipanggil bila env kurang');
      },
    });
    const mailer1 = new FakeMailer();
    const app1 = makeApp(linkConfigGen, mailer1);
    const errorSpy = captureConsoleError(t);

    const res1 = await postForgot(app1, { email: 'u1@example.com' }, { ip: '10.20.0.1' });
    assert.equal(res1.status, 500);
    assert.deepEqual(await asJson(res1), { error: 'Internal Server Error' });
    assert.equal(errorSpy.mock.callCount(), 1);
    assert.equal(errorSpy.mock.calls[0].arguments[0], '[password-reset] gagal stage=config code=MISSING_ENV');
    assert.equal(mailer1.calls.length, 0);

    errorSpy.mock.restore();
    const errorSpy2 = captureConsoleError(t);
    const mailerConfigOnly = createSmtpPasswordResetMailer({
      env: { SMTP_USER: 'ada@example.com' },
      loadCreateTransport: async () => {
        throw new Error('loader tidak boleh dipanggil bila SMTP_PASS kurang');
      },
    });
    const res2 = await postForgot(makeApp(new FakeLinkGenerator(), mailerConfigOnly), {
      email: 'u2@example.com',
    }, { ip: '10.20.0.2' });
    assert.equal(res2.status, 500);
    assert.deepEqual(await asJson(res2), { error: 'Internal Server Error' });
    assert.equal(errorSpy2.mock.callCount(), 1);
    assert.equal(errorSpy2.mock.calls[0].arguments[0], '[password-reset] gagal stage=config code=MISSING_ENV');
  });

  it('auth/internal-error pesan lain, auth/invalid-credential, dan kegagalan load modul -> 500 stage=link (bukan 200 netral)', async (t) => {
    const nonNeutralLinkErrors: unknown[] = [
      { code: 'auth/internal-error', message: 'Backend timeout connecting to identity platform' },
      { code: 'auth/invalid-credential', message: 'Invalid service account key user@example.com' },
      new Error('FIREBASE_PRIVATE_KEY is not set or leaked message user@example.com'),
    ];

    for (const [index, errObj] of nonNeutralLinkErrors.entries()) {
      const linkGen = new FakeLinkGenerator();
      linkGen.errorToThrow = errObj;
      const mailer = new FakeMailer();
      const errorSpy = captureConsoleError(t);

      const res = await postForgot(makeApp(linkGen, mailer), { email: `u${index}@example.com` }, {
        ip: `10.30.0.${index + 1}`,
      });
      assert.equal(res.status, 500);
      assert.deepEqual(await asJson(res), { error: 'Internal Server Error' });
      assert.equal(mailer.calls.length, 0);
      assert.equal(errorSpy.mock.callCount(), 1);
      const line = String(errorSpy.mock.calls[0].arguments[0]);
      assert.ok(line.startsWith('[password-reset] gagal stage=link code='));
      assert.ok(!line.includes('user@example.com'));
      assert.ok(!line.includes('message'));
      errorSpy.mock.restore();
    }
  });

  it('kegagalan dynamic import firebase-admin & nodemailer hanya mengenai endpoint ini; /health, /transactions, /savings tetap jalan', async (t) => {
    const brokenLinkGen = createFirebasePasswordResetLinkGenerator({
      env: {
        FIREBASE_PROJECT_ID: 'proj',
        FIREBASE_CLIENT_EMAIL: 'sa@proj.iam.gserviceaccount.com',
        FIREBASE_PRIVATE_KEY: 'key',
      },
      loadFirebase: async () => {
        throw Object.assign(new Error('Cannot find module firebase-admin'), { code: 'ERR_MODULE_NOT_FOUND' });
      },
    });

    const app1 = createApp({
      verifyToken: async (token) => {
        const claims = CLAIMS[token];
        if (!claims) throw new AuthError();
        return claims;
      },
      getDb: async () => db,
      getSavingsBatchRunner: async () => runner,
      passwordResetLinkGenerator: brokenLinkGen,
      passwordResetMailer: new FakeMailer(),
    });

    const errorSpy = captureConsoleError(t);
    const forgotRes = await postForgot(app1, { email: 'ok@example.com' }, { ip: '10.40.0.1' });
    assert.equal(forgotRes.status, 500);
    assert.equal(errorSpy.mock.callCount(), 1);
    assert.equal(
      errorSpy.mock.calls[0].arguments[0],
      '[password-reset] gagal stage=config code=ERR_MODULE_NOT_FOUND',
    );
    errorSpy.mock.restore();

    const healthRes = await app1.request('/health');
    assert.equal(healthRes.status, 200);
    assert.deepEqual(await asJson(healthRes), { status: 'ok' });

    const txRes = await app1.request('/transactions', {
      headers: { Authorization: `Bearer ${TOKEN_A}` },
    });
    assert.equal(txRes.status, 200);

    const savingsRes = await app1.request('/savings/targets', {
      headers: { Authorization: `Bearer ${TOKEN_A}` },
    });
    assert.equal(savingsRes.status, 200);

    // Dynamic import nodemailer gagal saat dipakai -> /health tetap 200 di app terpisah dengan mailer default factory
    const brokenMailer = createSmtpPasswordResetMailer({
      env: { SMTP_USER: 'smtp@example.com', SMTP_PASS: 'secret' },
      loadCreateTransport: async () => {
        throw Object.assign(new Error('Cannot find module nodemailer'), { code: 'ERR_MODULE_NOT_FOUND' });
      },
    });
    const app2 = makeApp(new FakeLinkGenerator(), brokenMailer);
    const errorSpy2 = captureConsoleError(t);
    const res2 = await postForgot(app2, { email: 'ok2@example.com' }, { ip: '10.40.0.2' });
    assert.equal(res2.status, 500);
    assert.equal(errorSpy2.mock.callCount(), 1);
    assert.equal(
      errorSpy2.mock.calls[0].arguments[0],
      '[password-reset] gagal stage=config code=ERR_MODULE_NOT_FOUND',
    );
    errorSpy2.mock.restore();
    assert.equal((await app2.request('/health')).status, 200);
  });
});

describe('POST /api/auth/forgot-password — kegagalan rate limit DB (stage=db)', () => {
  it('runner.batch gagal: 500 generik, tepat 1 baris log stage=db code=40P01 tanpa SQL/message/hash/email/params', async (t) => {
    const linkGen = new FakeLinkGenerator();
    const mailer = new FakeMailer();
    const dbError = Object.assign(
      new Error(
        'deadlock detected; SQL: INSERT INTO password_reset_attempts ... params=[hashrahasia, user@example.com]',
      ),
      { code: '40P01' },
    );
    const app = createApp({
      verifyToken: async () => CLAIMS[TOKEN_A],
      getDb: async () => db,
      getSavingsBatchRunner: async () => ({
        batch: async () => {
          throw dbError;
        },
      }),
      passwordResetLinkGenerator: linkGen,
      passwordResetMailer: mailer,
    });
    const errorSpy = captureConsoleError(t);

    const res = await postForgot(app, { email: 'user@example.com' }, { ip: '203.0.113.50' });
    assert.equal(res.status, 500);
    assert.deepEqual(await asJson(res), { error: 'Internal Server Error' });

    assert.equal(errorSpy.mock.callCount(), 1, 'hanya satu panggilan console.error');
    const args = errorSpy.mock.calls[0].arguments as unknown[];
    assert.equal(args.length, 1);
    const line = args[0];
    assert.equal(line, '[password-reset] gagal stage=db code=40P01');
    assert.equal(typeof line, 'string');
    for (const forbidden of ['deadlock', 'password_reset_attempts', 'hashrahasia', 'example.com', '203.0.113.50', 'SELECT']) {
      assert.ok(!(line as string).includes(forbidden), `log tidak boleh memuat ${forbidden}`);
    }

    assert.equal(linkGen.calls.length, 0);
    assert.equal(mailer.calls.length, 0);
    assert.equal(await countAttempts(), 0);
  });

  it('runner.batch gagal tanpa err.code yang valid: log code=UNKNOWN (termasuk code ber-newline)', async (t) => {
    for (const failingError of [
      new Error('koneksi putus saat query user@example.com'),
      { code: '08006\nSELECT email FROM users' },
      { code: '42P01; DROP TABLE x' },
    ]) {
      const app = createApp({
        verifyToken: async () => CLAIMS[TOKEN_A],
        getDb: async () => db,
        getSavingsBatchRunner: async () => ({
          batch: async () => {
            throw failingError;
          },
        }),
        passwordResetLinkGenerator: new FakeLinkGenerator(),
        passwordResetMailer: new FakeMailer(),
      });
      const errorSpy = captureConsoleError(t);

      const res = await postForgot(app, { email: 'user@example.com' }, { ip: '10.60.0.1' });
      assert.equal(res.status, 500);
      assert.deepEqual(await asJson(res), { error: 'Internal Server Error' });
      assert.equal(errorSpy.mock.callCount(), 1);
      const line = errorSpy.mock.calls[0].arguments[0];
      assert.equal(line, '[password-reset] gagal stage=db code=UNKNOWN');
      assert.ok(!String(line).includes('\n'));
      errorSpy.mock.restore();
    }
  });

  it('getSavingsBatchRunner() gagal saat mengambil runner: 500 generik, 1 baris stage=db, tanpa detail koneksi/SQL', async (t) => {
    for (const [errObj, expectedCode] of [
      [
        Object.assign(new Error('connect ECONNREFUSED db-host-neon rahasia DATABASE_URL password'), { code: 'ECONNREFUSED' }),
        'ECONNREFUSED',
      ],
      [new Error('gagal init pool postgres password=rahasia-beneran'), 'UNKNOWN'],
    ] as const) {
      const linkGen = new FakeLinkGenerator();
      const mailer = new FakeMailer();
      const app = createApp({
        verifyToken: async () => CLAIMS[TOKEN_A],
        getDb: async () => db,
        getSavingsBatchRunner: async () => {
          throw errObj;
        },
        passwordResetLinkGenerator: linkGen,
        passwordResetMailer: mailer,
      });
      const errorSpy = captureConsoleError(t);

      const res = await postForgot(app, { email: 'u@example.com' }, { ip: '10.60.0.2' });
      assert.equal(res.status, 500);
      assert.deepEqual(await asJson(res), { error: 'Internal Server Error' });
      assert.equal(errorSpy.mock.callCount(), 1);
      const line = String(errorSpy.mock.calls[0].arguments[0]);
      assert.equal(line, `[password-reset] gagal stage=db code=${expectedCode}`);
      assert.ok(!line.includes('db-host-neon'));
      assert.ok(!line.includes('rahasia'));
      assert.equal(linkGen.calls.length, 0);
      assert.equal(mailer.calls.length, 0);
      errorSpy.mock.restore();
    }
  });
});

describe('Regresi CommonJS require firebase-admin (ERR_REQUIRE_ESM jwks-rsa di Vercel)', () => {
  it('child process node --no-experimental-require-module -e "require(\'firebase-admin/auth\')" berhasil exit 0', { timeout: 30_000 }, () => {
    const result = spawnSync(
      process.execPath,
      ['--no-experimental-require-module', '-e', "require('firebase-admin/auth')"],
      {
        cwd: BACKEND_ROOT,
        encoding: 'utf8',
        timeout: 25_000,
        env: { ...process.env },
      },
    );
    assert.equal(
      result.status,
      0,
      `repro require('firebase-admin/auth') gagal (status=${result.status}, signal=${result.signal}, error=${result.error?.message}):\n${result.stderr}`,
    );
  });

  it('jose milik proyek tetap major 6 (ESM) dan firebase-admin/app + nodemailer tetap bisa di-import dinamis', async () => {
    const josePkgPath = fileURLToPath(new URL('../../node_modules/jose/package.json', import.meta.url));
    const josePkg = JSON.parse(readFileSync(josePkgPath, 'utf8')) as { version: string; type?: string };
    assert.match(josePkg.version, /^6\./, `jose root harus v6, bukan ${josePkg.version}`);
    assert.equal(josePkg.type, 'module');

    const firebaseApp = await import('firebase-admin/app');
    const firebaseAuth = await import('firebase-admin/auth');
    const nodemailer = await import('nodemailer');
    assert.equal(typeof firebaseApp.initializeApp, 'function');
    assert.equal(typeof firebaseApp.cert, 'function');
    assert.equal(typeof firebaseAuth.getAuth, 'function');
    assert.equal(typeof nodemailer.createTransport, 'function');
  });
});

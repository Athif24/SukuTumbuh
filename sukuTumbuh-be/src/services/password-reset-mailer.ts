export const PASSWORD_RESET_IGNORE_NOTE =
  'Jika bukan kamu yang meminta, abaikan email ini. Kata sandimu tidak berubah.';

export type PasswordResetEmailContent = {
  subject: string;
  text: string;
  html: string;
};

export type PasswordResetEmailMessage = PasswordResetEmailContent & {
  to: string;
};

export interface PasswordResetMailer {
  sendPasswordResetEmail(input: PasswordResetEmailMessage): Promise<void>;
}

export type SmtpTransportConfig = {
  host: string;
  port: number;
  secure: boolean;
  auth: { user: string; pass: string };
};

export type SmtpTransporter = {
  sendMail(message: {
    from: string;
    to: string;
    subject: string;
    text: string;
    html: string;
  }): Promise<unknown>;
};

export type CreateSmtpTransport = (config: SmtpTransportConfig) => SmtpTransporter;

// Error internal dengan pesan tetap dan code terfilter agar aman di-log satu baris.
// Tidak pernah membawa message/objek error asli dari SMTP maupun modul lain.
export class SmtpPasswordResetError extends Error {
  readonly stage: 'config' | 'smtp';
  readonly code: string;

  constructor(stage: 'config' | 'smtp', code: string) {
    super('Password reset mail delivery failed');
    this.name = 'SmtpPasswordResetError';
    this.stage = stage;
    this.code = code;
  }
}

export function sanitizePasswordResetErrorCode(err: unknown): string {
  if (typeof err !== 'object' || err === null || !('code' in err)) return 'UNKNOWN';
  const raw = (err as { code?: unknown }).code;
  if (typeof raw !== 'string') return 'UNKNOWN';
  return /^[A-Za-z0-9_./-]{1,64}$/.test(raw) ? raw : 'UNKNOWN';
}

function escapeHtml(value: string): string {
  return value
    .replace(/&/g, '&amp;')
    .replace(/</g, '&lt;')
    .replace(/>/g, '&gt;')
    .replace(/"/g, '&quot;');
}

export function buildPasswordResetEmailContent(link: string): PasswordResetEmailContent {
  const escapedLink = escapeHtml(link);
  const subject = 'Atur ulang kata sandi SukuTumbuh';

  const text = [
    'Atur ulang kata sandi',
    '',
    'Kami menerima permintaan untuk membuat kata sandi baru untuk akun SukuTumbuh kamu.',
    '',
    'Buat kata sandi baru:',
    link,
    '',
    'Jika tombol atau tautan tidak berfungsi, salin dan buka tautan cadangan berikut di browser:',
    link,
    '',
    PASSWORD_RESET_IGNORE_NOTE,
  ].join('\n');

  const html = `<!DOCTYPE html>
<html lang="id">
<head>
  <meta charset="UTF-8" />
  <meta name="viewport" content="width=device-width, initial-scale=1.0" />
  <title>Atur ulang kata sandi</title>
</head>
<body style="margin:0;padding:24px;background-color:#F7F2E7;color:#3B281E;font-family:Arial,sans-serif;line-height:1.6;">
  <table role="presentation" width="100%" cellpadding="0" cellspacing="0" border="0" style="background-color:#F7F2E7;">
    <tr>
      <td align="center" style="padding:16px;">
        <table role="presentation" width="100%" cellpadding="0" cellspacing="0" border="0" style="max-width:480px;background-color:#FFFDF9;border-radius:12px;color:#3B281E;">
          <tr>
            <td style="padding:32px;color:#3B281E;">
              <h1 style="margin:0 0 16px;font-size:22px;color:#3B281E;">Atur ulang kata sandi</h1>
              <p style="margin:0 0 24px;color:#3B281E;">Kami menerima permintaan untuk membuat kata sandi baru untuk akun SukuTumbuh kamu. Ketuk tombol di bawah ini untuk melanjutkan:</p>
              <p style="margin:0 0 24px;text-align:center;">
                <a href="${escapedLink}" style="display:inline-block;background-color:#1B4D2E;color:#FFFDF9;text-decoration:none;padding:12px 24px;border-radius:8px;font-weight:bold;">Buat kata sandi baru</a>
              </p>
              <p style="margin:0 0 8px;font-size:14px;color:#3B281E;">Jika tombol tidak berfungsi, salin dan buka tautan cadangan berikut di browser:</p>
              <p style="margin:0 0 24px;font-size:13px;word-break:break-all;color:#3B281E;"><a href="${escapedLink}" style="color:#1B4D2E;text-decoration:underline;">${escapedLink}</a></p>
              <p style="margin:0;font-size:13px;color:#3B281E;">${PASSWORD_RESET_IGNORE_NOTE}</p>
            </td>
          </tr>
        </table>
      </td>
    </tr>
  </table>
</body>
</html>`;

  return { subject, text, html };
}

const defaultLoadCreateTransport = async (): Promise<CreateSmtpTransport> => {
  const nodemailer = await import('nodemailer');
  return (config) =>
    nodemailer.createTransport(
      config as Parameters<typeof nodemailer.createTransport>[0],
    ) as unknown as SmtpTransporter;
};

export function createSmtpPasswordResetMailer(options?: {
  env?: Record<string, string | undefined>;
  loadCreateTransport?: () => Promise<CreateSmtpTransport>;
}): PasswordResetMailer {
  let cached: { transporter: SmtpTransporter; user: string; pass: string } | null = null;

  return {
    async sendPasswordResetEmail(input: PasswordResetEmailMessage): Promise<void> {
      const env = options?.env ?? process.env;
      const smtpUser = env.SMTP_USER?.trim();
      const smtpPass = env.SMTP_PASS;
      if (!smtpUser || !smtpPass) {
        throw new SmtpPasswordResetError('config', 'MISSING_ENV');
      }

      if (!cached || cached.user !== smtpUser || cached.pass !== smtpPass) {
        try {
          const createTransport = options?.loadCreateTransport
            ? await options.loadCreateTransport()
            : await defaultLoadCreateTransport();
          const transporter = createTransport({
            host: 'smtp.gmail.com',
            port: 465,
            secure: true,
            auth: { user: smtpUser, pass: smtpPass },
          });
          cached = { transporter, user: smtpUser, pass: smtpPass };
        } catch (err) {
          throw new SmtpPasswordResetError('config', sanitizePasswordResetErrorCode(err));
        }
      }

      await cached.transporter.sendMail({
        from: `"SukuTumbuh" <${smtpUser}>`,
        to: input.to,
        subject: input.subject,
        text: input.text,
        html: input.html,
      });
    },
  };
}

export const smtpPasswordResetMailer: PasswordResetMailer =
  createSmtpPasswordResetMailer();

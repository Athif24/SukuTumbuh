import type { Context } from 'hono';
import { HTTPException } from 'hono/http-exception';
import type { ContentfulStatusCode } from 'hono/utils/http-status';

export const ERROR_CODES = {
  ID_CONFLICT: 'ID_CONFLICT',
  INSUFFICIENT_SAVINGS: 'INSUFFICIENT_SAVINGS',
} as const;

export type ErrorCode = (typeof ERROR_CODES)[keyof typeof ERROR_CODES];

/// HTTPException dengan kode mesin untuk antrean offline mobile.
/// Response lama tanpa `code` tidak berubah bentuk (`{ error }`).
export class ApiError extends HTTPException {
  constructor(status: ContentfulStatusCode, message: string, readonly code: ErrorCode) {
    super(status, { message });
    this.name = 'ApiError';
  }
}

function safeLogValue(value: unknown): string {
  if (typeof value === 'string' && /^[A-Za-z0-9_./-]{1,64}$/.test(value)) {
    return value;
  }
  return 'UNKNOWN';
}

function safeLogPath(path: string): string {
  const cleaned = path.replace(/[^A-Za-z0-9_./-]/g, '_');
  return cleaned.length <= 128 ? cleaned : `${cleaned.slice(0, 128)}...`;
}

export function errorHandler(err: Error, c: Context) {
  if (err instanceof HTTPException) {
    const code = err instanceof ApiError ? err.code : undefined;
    return c.json(code ? { error: err.message, code } : { error: err.message }, err.status);
  }

  const name = safeLogValue(err.name);
  const code = safeLogValue((err as { code?: unknown }).code);
  console.error(
    `[error] name=${name} code=${code} method=${c.req.method} path=${safeLogPath(c.req.path)}`,
  );
  return c.json({ error: 'Internal Server Error' }, 500);
}

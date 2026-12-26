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

export function errorHandler(err: Error, c: Context) {
  if (err instanceof HTTPException) {
    const code = err instanceof ApiError ? err.code : undefined;
    return c.json(code ? { error: err.message, code } : { error: err.message }, err.status);
  }

  console.error(err);
  return c.json({ error: 'Internal Server Error' }, 500);
}

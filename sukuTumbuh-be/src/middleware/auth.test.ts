import assert from 'node:assert/strict';
import { describe, it } from 'node:test';

import { createApp } from '../index.js';
import { AuthError, type VerifiedFirebaseToken } from './auth.js';

const VALID_CLAIMS: VerifiedFirebaseToken = {
  uid: 'test-uid',
  email: 'user@example.com',
  name: 'Test User',
};

function createTestApp(verifyToken = async (_token: string) => VALID_CLAIMS) {
  return createApp({
    verifyToken,
    getDb: async () => ({}) as never,
  });
}

describe('auth middleware (401)', () => {
  it('GET /me tanpa Authorization menghasilkan 401', async () => {
    const res = await createTestApp().request('/me');
    assert.equal(res.status, 401);
    assert.deepEqual(await res.json(), { error: 'Unauthorized' });
  });

  it('GET /me dengan skema selain Bearer menghasilkan 401', async () => {
    const res = await createTestApp().request('/me', {
      headers: { Authorization: 'Basic dXNlcjpwYXNz' },
    });
    assert.equal(res.status, 401);
  });

  it('GET /me dengan Bearer kosong menghasilkan 401', async () => {
    const res = await createTestApp().request('/me', {
      headers: { Authorization: 'Bearer ' },
    });
    assert.equal(res.status, 401);
  });

  it('GET /me dengan token ditolak verifier menghasilkan 401', async () => {
    const rejectionReasons = [
      'invalid signature',
      'token expired',
      'wrong issuer',
      'wrong audience',
      'empty sub',
    ];

    for (const reason of rejectionReasons) {
      const app = createTestApp(async () => {
        throw new AuthError();
      });
      const res = await app.request('/me', {
        headers: { Authorization: `Bearer invalid.${reason}.token` },
      });
      assert.equal(res.status, 401, reason);
      assert.deepEqual(await res.json(), { error: 'Unauthorized' });
    }
  });

  it('PATCH /me dan DELETE /me tanpa token menghasilkan 401', async () => {
    const app = createTestApp();

    const patchRes = await app.request('/me', {
      method: 'PATCH',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({ name: 'Baru' }),
    });
    assert.equal(patchRes.status, 401);

    const deleteRes = await app.request('/me', { method: 'DELETE' });
    assert.equal(deleteRes.status, 401);
  });

  it('GET /health tetap 200 tanpa auth', async () => {
    const res = await createTestApp().request('/health');
    assert.equal(res.status, 200);
    assert.deepEqual(await res.json(), { status: 'ok' });
  });

  it('error selain AuthError tidak diubah menjadi 401', async () => {
    const app = createTestApp(async () => {
      throw new Error('FIREBASE_PROJECT_ID is not set');
    });
    const res = await app.request('/me', {
      headers: { Authorization: 'Bearer some.token.value' },
    });
    assert.equal(res.status, 500);
    assert.deepEqual(await res.json(), { error: 'Internal Server Error' });
  });
});

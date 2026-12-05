import assert from 'node:assert/strict'
import { test } from 'node:test'
import { waitForDatabase } from '../web/src/api.js'

test('Ready database allows startup immediately', async t => {
  const fetch = t.mock.method(globalThis, 'fetch', async () => ({ ok: true }))
  await waitForDatabase()
  assert.equal(fetch.mock.callCount(), 1)
  assert.equal(fetch.mock.calls[0].arguments[0], '/api/health')
})

test('Startup waits for SQL Server and repeats only readiness reads', async t => {
  let requests = 0
  const fetch = t.mock.method(globalThis, 'fetch', async () => (++requests < 3
    ? { ok: false, status: 503 } : { ok: true }))
  await waitForDatabase({ timeoutMs: 1000, retryDelayMs: 1 })
  assert.equal(requests, 3)
  for (const { arguments: [path, options] } of fetch.mock.calls) {
    assert.equal(path, '/api/health')
    assert.equal(options.method, undefined)
    assert.equal(options.cache, 'no-store')
  }
})

test('Temporary network failure is retried during startup', async t => {
  let requests = 0
  t.mock.method(globalThis, 'fetch', async () => {
    if (++requests === 1) throw new TypeError('Network unavailable')
    return { ok: true }
  })
  await waitForDatabase({ timeoutMs: 1000, retryDelayMs: 1 })
  assert.equal(requests, 2)
})

test('Unavailable database has a bounded wait and an actionable error', async t => {
  t.mock.method(globalThis, 'fetch', async () => ({ ok: false, status: 503 }))
  await assert.rejects(waitForDatabase({ timeoutMs: 15, retryDelayMs: 1 }),
    error => error.status === 503 && error.message.includes('Docker'))
})

test('Unexpected server errors are reported without a retry loop', async t => {
  const fetch = t.mock.method(globalThis, 'fetch', async () => ({ ok: false, status: 500 }))
  await assert.rejects(waitForDatabase(), error => error.status === 500)
  assert.equal(fetch.mock.callCount(), 1)
})

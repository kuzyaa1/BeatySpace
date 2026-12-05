let csrfToken

export async function waitForDatabase({ timeoutMs = 45000, retryDelayMs = 1500 } = {}) {
  const deadline = Date.now() + timeoutMs
  do {
    const controller = new AbortController()
    const timer = setTimeout(() => controller.abort(), Math.min(5000, Math.max(1, deadline - Date.now())))
    try {
      const response = await fetch('/api/health', { cache: 'no-store', signal: controller.signal })
      if (response.ok) return
      if (response.status !== 503) {
        const error = new Error('Не удалось проверить готовность приложения. Повторите подключение.')
        error.status = response.status
        throw error
      }
    } catch (failure) {
      if (failure.status) throw failure
      // Only readiness checks are retried; payments and other writes are never replayed.
    } finally {
      clearTimeout(timer)
    }
    const remaining = deadline - Date.now()
    if (remaining <= 0) break
    await new Promise(resolve => setTimeout(resolve, Math.min(retryDelayMs, remaining)))
  } while (Date.now() < deadline)
  const error = new Error('Нет соединения с базой данных. Убедитесь, что Docker запущен, и повторите подключение.')
  error.status = 503
  throw error
}

export function resetToken() {
  csrfToken = undefined
}

export async function api(path, method = 'GET', body) {
  const headers = { Accept: 'application/json' }
  if (method !== 'GET') {
    csrfToken ??= (await api('/auth/csrf')).token
    headers['X-CSRF-TOKEN'] = csrfToken
  }
  if (body !== undefined) {
    headers['Content-Type'] = 'application/json'
  }
  const response = await fetch('/api' + path, {
    method, headers, body: body === undefined ? undefined : JSON.stringify(body),
  })
  if (!response.ok) {
    const payload = await response.json().catch(() => ({}))
    const defaults = {
      400: 'Проверьте заполнение полей.',
      401: 'Войдите в систему.',
      403: 'У вашей роли нет доступа к этой операции.',
      404: 'Запись не найдена.',
      409: 'Операция нарушает правила салона.',
      429: 'Слишком много запросов. Повторите через минуту.',
    }
    const error = new Error(payload.message || payload.detail || defaults[response.status] || 'Сервис временно недоступен.')
    error.status = response.status
    throw error
  }
  return response.status === 204 ? undefined : response.json()
}

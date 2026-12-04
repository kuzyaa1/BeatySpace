let csrfToken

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

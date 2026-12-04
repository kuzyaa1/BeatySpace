<script setup>
import { onMounted, ref } from 'vue'
import { api } from './api.js'

const tabs = [
  ['database', 'Состояние БД'],
  ['audit', 'Журнал'],
  ['backups', 'Резервные копии'], ['archive', 'Архив'], ['security', 'Защита данных'],
]
const dateTime = new Intl.DateTimeFormat('ru-RU', { dateStyle: 'short', timeStyle: 'short', timeZone: 'Europe/Moscow' })
const number = new Intl.NumberFormat('ru-RU', { maximumFractionDigits: 1 })
const current = ref('database')
const busy = ref(false)
const feedback = ref('')
const error = ref('')
const auditSearch = ref('')
const auditPage = ref(1)
const audit = ref({ rows: [], hasMore: false })
const backups = ref([])
const archive = ref([])
const security = ref(null)
const settings = ref(null)
const overview = ref(null)
const database = ref(null)
const restore = ref(null)
const confirmation = ref('')
const recovered = ref('')
function time(value) {
  return value ? dateTime.format(new Date(value)) : '—'
}

function date(value) {
  return value.split('-').reverse().join('.')
}

function size(bytes) {
  return number.format(bytes / (1024 * 1024)) + ' МБ'
}

async function perform(action, success = '') {
  if (busy.value) return
  busy.value = true
  feedback.value = ''
  error.value = ''
  try {
    await action()
    if (success) feedback.value = success
  } catch (failure) {
    error.value = failure.message
  } finally {
    busy.value = false
  }
}

async function load() {
  overview.value = await api('/admin/overview')
  if (current.value === 'database') {
    database.value = await api('/admin/database')
  } else if (current.value === 'audit') {
    audit.value = await api('/admin/audit?' + new URLSearchParams({ search: auditSearch.value, page: auditPage.value }))
  } else if (current.value === 'backups') {
    const [policy, rows] = await Promise.all([api('/admin/settings'), api('/admin/backups')])
    settings.value = policy
    backups.value = rows
  } else if (current.value === 'archive') {
    const [policy, rows] = await Promise.all([api('/admin/settings'), api('/admin/archive')])
    settings.value = policy
    archive.value = rows
  } else if (current.value === 'security') {
    const [policy, counts] = await Promise.all([api('/admin/settings'), api('/admin/security')])
    settings.value = policy
    security.value = counts
  }
}

function switchTo(tab) {
  return perform(async () => {
    current.value = tab
    restore.value = null
    confirmation.value = ''
    await load()
  })
}

onMounted(() => switchTo('database'))

function checkDatabase() {
  return perform(async () => {
    const result = await api('/admin/database/check', 'POST')
    await load()
    feedback.value = result.message
  })
}

function showAudit(page) {
  return perform(async () => {
    auditPage.value = page
    await load()
  })
}

function saveSettings() {
  return perform(async () => {
    await api('/admin/settings', 'PUT', settings.value)
    await load()
  }, 'Настройки сохранены.')
}

function backupAction(action, row) {
  if (action === 'delete' && !window.confirm('Удалить файл «' + row.fileName + '»?')) return
  return perform(async () => {
    if (action === 'create') {
      await api('/admin/backups', 'POST')
      feedback.value = 'Копия создана и проверена.'
    } else if (action === 'retention') {
      const result = await api('/admin/backups/retention', 'POST')
      feedback.value = 'Удалено просроченных копий: ' + result.count + '.'
    } else if (action === 'verify') {
      await api('/admin/backups/' + row.id + '/verify', 'POST')
      feedback.value = 'SQL Server подтвердил читаемость копии.'
    } else if (action === 'delete') {
      await api('/admin/backups/' + row.id, 'DELETE')
      feedback.value = 'Файл копии удалён.'
    }
    await load()
  })
}

function restoreBackup() {
  return perform(async () => {
    const result = await api('/admin/backups/' + restore.value.id + '/restore', 'POST',
      { confirmation: confirmation.value })
    recovered.value = result.database
    restore.value = null
    confirmation.value = ''
    await load()
  }, 'Копия восстановлена и проверена.')
}

function archiveNow() {
  return perform(async () => {
    await api('/admin/settings', 'PUT', settings.value)
    const result = await api('/admin/archive', 'POST')
    await load()
    feedback.value = 'Перенесено в архив: ' + result.count + '.'
  })
}

function reopen(row) {
  return perform(async () => {
    await api('/admin/archive/' + row.appointment.id, 'DELETE')
    await load()
  }, 'Запись возвращена в рабочий список.')
}

function protectContacts() {
  return perform(async () => {
    await api('/admin/settings', 'PUT', settings.value)
    const result = await api('/admin/security/protect', 'POST')
    await load()
    feedback.value = 'Защищено персональных полей: ' + result.count + '.'
  })
}
</script>

<template>
  <section class="admin-intro">
    <span class="admin-kicker">SQL SERVER · BEAUTYSPACE</span>
    <h1>Панель администратора БД</h1>
    <p v-if="overview">База {{ overview.database }} · {{ overview.edition }}</p>
    <p v-else>Обслуживание базы данных, резервные копии и контроль её работы.</p>
  </section>
  <nav class="nav admin-nav" aria-label="Разделы администрирования">
    <button v-for="[key, label] in tabs" :key="key" class="tab" :class="{ selected: current === key }"
            :aria-current="current === key ? 'page' : undefined" :disabled="busy" @click="switchTo(key)">{{ label }}</button>
  </nav>
  <p v-if="busy" class="muted admin-loading" role="status">Выполняется операция…</p>
  <p v-if="error" class="notice error" role="alert">{{ error }}</p>
  <p v-if="feedback" class="notice" role="status">{{ feedback }}</p>

  <template v-if="current === 'database' && database">
    <div class="metrics admin-help">
      <section class="panel metric"><span>Состояние базы</span><strong>{{ database.state === 'ONLINE' ? 'Доступна' : database.state }}</strong></section>
      <section class="panel metric"><span>Размер базы</span><strong>{{ database.sizeMb }} МБ</strong></section>
      <section class="panel metric"><span>Предметных таблиц</span><strong>{{ overview.tables }}</strong></section>
    </div>
    <section class="panel">
      <h2>Объекты и целостность данных</h2>
      <div class="metrics">
        <div class="metric"><span>Процедуры</span><strong>{{ database.procedures }}</strong></div>
        <div class="metric"><span>Функции</span><strong>{{ database.functions }}</strong></div>
        <div class="metric"><span>Триггеры</span><strong>{{ database.triggers }}</strong></div>
      </div>
      <p class="muted admin-help">Последняя успешная проверка {{ time(database.lastChecked) }}</p>
      <button class="admin-help" :disabled="busy" @click="checkDatabase">Проверить целостность БД</button>
      <p class="muted admin-help">SQL Server проверит страницы данных, индексы и связи. Результат сохранится в журнале.</p>
    </section>
  </template>

  <section v-if="current === 'audit'" class="panel">
    <h2>Журнал действий</h2>
    <form class="form-grid" @submit.prevent="showAudit(1)">
      <label>Логин, объект или действие<input v-model.trim="auditSearch" type="search"></label>
      <button class="quiet" :disabled="busy">Найти</button>
    </form>
    <p v-if="!audit.rows.length" class="muted admin-help">Подходящих событий нет.</p>
    <div v-else class="table-wrap admin-table" tabindex="0"><table>
      <thead><tr><th>Дата и время</th><th>Кто</th><th>Действие</th><th>Объект</th><th>Подробности</th></tr></thead>
      <tbody><tr v-for="row in audit.rows" :key="row.id">
        <td class="nowrap">{{ time(row.eventDate) }}</td><td>{{ row.actor }}</td><td>{{ row.action }}</td>
        <td>{{ row.entity }}<span v-if="row.entityId"> № {{ row.entityId }}</span></td>
        <td><details v-if="row.oldValue || row.newValue"><summary>Открыть</summary><pre>{{ row.oldValue }}{{ row.oldValue && row.newValue ? '\n' : '' }}{{ row.newValue }}</pre></details><span v-else>—</span></td>
      </tr></tbody>
    </table></div>
    <div class="admin-actions">
      <button class="quiet" :disabled="busy || auditPage === 1" @click="showAudit(auditPage - 1)">Назад</button>
      <span class="muted">Страница {{ auditPage }}</span>
      <button class="quiet" :disabled="busy || !audit.hasMore" @click="showAudit(auditPage + 1)">Дальше</button>
    </div>
  </section>

  <template v-if="current === 'backups' && settings">
    <section class="panel">
      <h2>Расписание и срок хранения</h2>
      <form class="form-grid" @submit.prevent="saveSettings">
        <label class="admin-check"><input v-model="settings.backupEnabled" type="checkbox"> Ежедневная копия</label>
        <label>Час по Москве<input v-model.number="settings.backupHour" required type="number" min="0" max="23"></label>
        <label>Хранить, дней<input v-model.number="settings.retentionDays" required type="number" min="1" max="365"></label>
        <button :disabled="busy">Сохранить</button>
      </form>
      <p class="muted admin-help">Расписание работает при запущенном приложении. Самая свежая копия сохраняется при очистке.</p>
    </section>
    <section class="panel">
      <h2>Файлы резервных копий</h2>
      <div class="admin-actions">
        <button :disabled="busy" @click="backupAction('create')">Создать копию</button>
        <button class="quiet" :disabled="busy" @click="backupAction('retention')">Удалить просроченные</button>
      </div>
      <p v-if="recovered" class="notice">В SSMS доступна восстановленная база <strong>{{ recovered }}</strong>.</p>
      <form v-if="restore" class="admin-restore" @submit.prevent="restoreBackup">
        <h3>Восстановить в отдельную базу</h3>
        <p>SQL Server создаст базу с суффиксом Recovery. Введи <strong>ВОССТАНОВИТЬ</strong> для подтверждения.</p>
        <div class="form-grid admin-help">
          <label>Подтверждение<input v-model.trim="confirmation" required autocomplete="off"></label>
          <button :disabled="busy || confirmation !== 'ВОССТАНОВИТЬ'">Запустить восстановление</button>
          <button type="button" class="quiet" :disabled="busy" @click="restore = null">Отмена</button>
        </div>
      </form>
      <p v-if="!backups.length" class="muted admin-help">Резервных копий пока нет.</p>
      <div v-else class="table-wrap admin-table" tabindex="0"><table>
        <thead><tr><th>Создана</th><th>Файл</th><th>Проверена</th><th>Восстановленная база</th><th>Действия</th></tr></thead>
        <tbody><tr v-for="(row, index) in backups" :key="row.id">
          <td>{{ time(row.createdAt) }}<small>{{ row.isAutomatic ? 'По расписанию' : 'Вручную' }}</small></td>
          <td class="long-value">{{ row.fileName }}<small>{{ size(row.sizeBytes) }}</small></td>
          <td>{{ time(row.verifiedAt) }}</td><td class="long-value">{{ row.recoveryDatabase || '—' }}</td>
          <td class="actions">
            <button class="quiet" :disabled="busy" @click="backupAction('verify', row)">Проверить</button>
            <button class="quiet" :disabled="busy" @click="restore = row; confirmation = ''">Восстановить</button>
            <button v-if="index !== 0" class="quiet danger" :disabled="busy" @click="backupAction('delete', row)">Удалить</button>
          </td>
        </tr></tbody>
      </table></div>
    </section>
  </template>

  <template v-if="current === 'archive' && settings">
    <section class="panel">
      <h2>Политика архивирования</h2>
      <form class="form-grid" @submit.prevent="saveSettings">
        <label>Возраст записи, дней<input v-model.number="settings.archiveAfterDays" required type="number" min="1" max="3650"></label>
        <label class="admin-check"><input v-model="settings.archiveEnabled" type="checkbox"> Автоматическое архивирование</label>
        <button :disabled="busy">Сохранить</button>
        <button type="button" class="quiet" :disabled="busy" @click="archiveNow">Архивировать сейчас</button>
      </form>
      <p class="muted admin-help">В архив попадают старые отмены, неявки и завершённые записи с оплаченными счетами. В рабочем интерфейсе архив доступен управляющему.</p>
    </section>
    <section class="panel">
      <h2>Архивные записи</h2>
      <p v-if="!archive.length" class="muted">Архивных записей пока нет.</p>
      <div v-else class="table-wrap" tabindex="0"><table>
        <thead><tr><th>Дата визита</th><th>Клиент</th><th>Мастер</th><th>Создана</th><th>Архивирована</th><th>Действия</th></tr></thead>
        <tbody><tr v-for="row in archive" :key="row.appointment.id">
          <td>{{ date(row.appointment.date) }}</td><td>{{ row.appointment.clientName }}</td><td>{{ row.appointment.masterName }}</td>
          <td>{{ time(row.appointment.createdAt) }}</td><td>{{ time(row.archivedAt) }}</td>
          <td><button class="quiet" :disabled="busy" @click="reopen(row)">Вернуть</button></td>
        </tr></tbody>
      </table></div>
    </section>
  </template>

  <template v-if="current === 'security' && settings">
    <section class="panel">
      <h2>Шифрование персональных данных</h2>
      <p>Защищаются ФИО, адреса электронной почты, телефоны и новые архивные снимки. Пароли сохраняются в виде хешей PBKDF2.</p>
      <p v-if="security" class="admin-help"><strong>{{ security.protected }} из {{ security.total }}</strong> персональных полей зашифровано.</p>
      <form class="form-grid admin-help" @submit.prevent="saveSettings">
        <label>Алгоритм<select v-model="settings.encryptionAlgorithm"><option>AES-256-GCM</option><option>AES-128-GCM</option></select></label>
        <button :disabled="busy">Сохранить настройку</button>
        <button type="button" class="quiet" :disabled="busy" @click="protectContacts">Зашифровать данные</button>
      </form>
      <p class="muted admin-help">Для переноса зашифрованных данных нужны ключ приложения и связанное хранилище ключей ASP.NET. SQL Server Express формирует копии в штатном формате .bak.</p>
    </section>
  </template>
</template>

<script setup>
import { computed, onMounted, reactive, ref } from 'vue'
import { api, resetToken, waitForDatabase } from './api.js'
import AdminPanel from './AdminPanel.vue'
import AnalyticsPanel from './AnalyticsPanel.vue'
import TeamPanel from './TeamPanel.vue'
import DashboardPanel from './DashboardPanel.vue'
import ExpensesPanel from './ExpensesPanel.vue'
import ClientRegistration from './ClientRegistration.vue'
import PasswordInput from './PasswordInput.vue'

const roleNames = { CLIENT: 'Клиент', MASTER: 'Мастер', MANAGER: 'Управляющий', DIRECTOR: 'Директор', ADMIN: 'Администратор БД' }
const titles = { overview: 'Обзор', team: 'Команда и смены', bookings: 'Записи', catalog: 'Каталог', invoices: 'Счета', expenses: 'Расходы', finance: 'Финансы', archive: 'Архив' }
const descriptions = {
  overview: 'Ближайшие визиты и важные показатели.',
  team: 'Расписание смен и услуги мастеров.',
  bookings: 'Запись на услуги и история посещений.',
  catalog: 'Категории, цены и длительность услуг.',
  invoices: 'Счета и остаток к оплате.',
  expenses: 'Расходы салона за выбранный период.',
  finance: 'Доходы, расходы и результаты работы салона.',
  archive: 'История завершённых и отменённых записей.',
}
const rolePages = {
  CLIENT: ['overview', 'bookings', 'invoices'],
  MASTER: ['overview', 'bookings', 'team'],
  MANAGER: ['overview', 'bookings', 'team', 'catalog', 'invoices', 'expenses'],
  DIRECTOR: ['finance'],
  ADMIN: [],
}
const pagePermissions = {
  overview: 'BOOKING_READ', team: 'SCHEDULE_READ', bookings: 'BOOKING_READ', catalog: 'CATALOG_WRITE', invoices: 'INVOICE_READ',
  expenses: 'EXPENSE_WRITE', finance: 'FINANCE_READ', archive: 'ARCHIVE_READ',
}
const statusNames = {
  NEW: 'Ожидает подтверждения', CONFIRMED: 'Подтверждена', IN_PROGRESS: 'В работе',
  COMPLETED: 'Завершена', CANCELLED: 'Отменена', NO_SHOW: 'Неявка',
  ACTIVE: 'Активна', INACTIVE: 'Скрыта', DISABLED: 'Отключена',
}
const currency = new Intl.NumberFormat('ru-RU', { style: 'currency', currency: 'RUB', maximumFractionDigits: 2 })
const calendarDate = new Intl.DateTimeFormat('ru-RU', { timeZone: 'Europe/Moscow' })
const day = new Intl.DateTimeFormat('sv-SE', { timeZone: 'Europe/Moscow' }).format(new Date())
const user = ref(null)
const view = ref('')
const busy = ref(false)
const starting = ref(true)
const startupError = ref('')
const message = ref('')
const error = ref('')
const login = reactive({ login: '', password: '' })
const registering = ref(false)

function registrationCompleted(accountLogin) {
  registering.value = false
  login.login = accountLogin
  login.password = ''
  error.value = ''
  message.value = 'Аккаунт клиента создан. Войдите с вашим логином и паролем.'
}

function switchAuthForm(register) {
  registering.value = register
  error.value = ''
  message.value = ''
  login.password = ''
}
const services = ref([])
const categories = ref([])
const masters = ref([])
const clients = ref([])
const appointments = ref([])
const slots = ref([])
const invoices = ref([])
const archived = ref([])
const booking = reactive({ clientId: '', serviceId: '', masterId: '', date: day, time: '' })
const payment = reactive({ invoiceId: '', amount: '', method: 'CARD' })
const draftService = reactive(newService())
const draftCategory = reactive({ id: null, name: '', description: '' })
const can = permission => user.value?.permissions?.includes(permission) ?? false
const mayBook = computed(() => ['CLIENT', 'MANAGER'].includes(user.value?.role) && can('BOOKING_CREATE'))
const manager = computed(() => user.value?.role === 'MANAGER')
const visiblePages = computed(() => {
  const pages = rolePages[user.value?.role] ?? []
  const available = pages.filter(page => can(pagePermissions[page]))
  return can('ARCHIVE_READ') ? [...available, 'archive'] : available
})
const invoiceable = computed(() => appointments.value.filter(row =>
  row.status === 'COMPLETED' && !invoices.value.some(invoice => invoice.appointmentId === row.id)))
const recordSearch = ref('')
const recordStatus = ref('')
const recordDate = ref('')
const visibleAppointments = computed(() => appointments.value.filter(row =>
  (!recordStatus.value || row.status === recordStatus.value) && (!recordDate.value || row.date === recordDate.value) &&
  (!recordSearch.value || [row.clientName, row.masterName, row.serviceNames].join(' ').toLowerCase().includes(recordSearch.value.toLowerCase()))))
const selectedService = computed(() => services.value.find(row => row.id === Number(booking.serviceId)))
const billFor = ref('')
let slotRequest = 0
let masterRequest = 0

function newService() {
  return { id: null, categoryId: '', name: '', description: '', price: '', durationMinutes: '', status: 'ACTIVE' }
}

function fmtDate(value) {
  return value?.includes('T') ? calendarDate.format(new Date(value)) : value?.split('-').reverse().join('.')
}

async function run(action, success = '') {
  if (busy.value) return
  busy.value = true
  error.value = ''
  message.value = ''
  try {
    await action()
    message.value = success
  } catch (failure) {
    error.value = failure.message
    if (failure.status === 401) {
      user.value = null
      view.value = ''
      resetToken()
    } else if (failure.status === 403) {
      user.value = await api('/auth/me')
      if (!visiblePages.value.includes(view.value)) view.value = ''
    }
  } finally {
    busy.value = false
  }
}

async function openPage(next) {
  await run(async () => {
    user.value = await api('/auth/me')
    view.value = visiblePages.value.includes(next) ? next : (visiblePages.value[0] ?? '')
    await refresh()
  })
}

async function refresh() {
  if (view.value === 'bookings') {
    appointments.value = await api('/appointments')
    if (mayBook.value) services.value = (await api('/catalog/services')).filter(row => row.status === 'ACTIVE')
    if (manager.value && mayBook.value) clients.value = await api('/clients')
  } else if (view.value === 'catalog') {
    ;[categories.value, services.value] = await Promise.all([api('/catalog/categories'), api('/catalog/services')])
  } else if (view.value === 'invoices') {
    invoices.value = await api('/invoices')
    if (manager.value && can('INVOICE_WRITE') && can('BOOKING_READ')) appointments.value = await api('/appointments')
  } else if (view.value === 'archive') {
    archived.value = await api('/archive')
  }
}

async function initialize() {
  starting.value = true
  startupError.value = ''
  try {
    await waitForDatabase()
    user.value = await api('/auth/me')
    if (visiblePages.value.length) await openPage(visiblePages.value[0])
  } catch (failure) {
    if (failure.status !== 401) startupError.value = failure.message
  } finally {
    starting.value = false
  }
}
onMounted(initialize)

function signIn() {
  return run(async () => {
    message.value = 'Проверяем соединение с базой данных…'
    await waitForDatabase()
    message.value = ''
    user.value = await api('/auth/login', 'POST', login)
    view.value = ''
    resetToken()
    login.password = ''
    if (visiblePages.value.length) {
      view.value = visiblePages.value[0]
      await refresh()
    }
  })
}

function signOut() {
  return run(async () => {
    await api('/auth/logout', 'POST')
    resetToken()
    user.value = null
    masterRequest++
    slotRequest++
    Object.assign(booking, { clientId: '', serviceId: '', masterId: '', date: day, time: '' })
    Object.assign(payment, { invoiceId: '', amount: '', method: 'CARD' })
    billFor.value = ''
    slots.value = []
    masters.value = []
    appointments.value = []
    invoices.value = []
  })
}

async function chooseService() {
  const request = ++masterRequest
  slotRequest++
  booking.masterId = ''
  booking.time = ''
  masters.value = []
  slots.value = []
  if (!booking.serviceId) return
  try {
    const rows = await api('/catalog/masters?' + new URLSearchParams({ serviceId: booking.serviceId }))
    if (request === masterRequest) masters.value = rows
  } catch (failure) {
    if (request === masterRequest) error.value = failure.message
  }
}

async function chooseSlot() {
  const request = ++slotRequest
  booking.time = ''
  slots.value = []
  if (!booking.serviceId || !booking.masterId || !booking.date) return
  const { serviceId, masterId, date } = booking
  try {
    const rows = await api('/catalog/availability?' + new URLSearchParams({ serviceId, masterId, date }))
    if (request === slotRequest) slots.value = rows
  } catch (failure) {
    if (request === slotRequest) error.value = failure.message
  }
}

function book() {
  return run(async () => {
    await api('/appointments', 'POST', {
      clientId: manager.value ? Number(booking.clientId) : null,
      masterId: Number(booking.masterId),
      date: booking.date,
      startTime: booking.time + ':00',
      serviceIds: [Number(booking.serviceId)],
    })
    await refresh()
    await chooseSlot()
  }, 'Запись создана.')
}

function actions(row) {
  if (!can('BOOKING_STATUS')) return []
  if (user.value.role === 'MASTER') {
    if (row.status === 'CONFIRMED') return [['IN_PROGRESS', 'Начать']]
    if (row.status === 'IN_PROGRESS') return [['COMPLETED', 'Завершить']]
    return []
  }
  if (row.status === 'NEW') return manager.value
    ? [['CONFIRMED', 'Подтвердить'], ['CANCELLED', 'Отменить']]
    : [['CANCELLED', 'Отменить']]
  if (row.status === 'CONFIRMED') return manager.value
    ? [['NO_SHOW', 'Неявка'], ['CANCELLED', 'Отменить']]
    : [['CANCELLED', 'Отменить']]
  return []
}

function changeStatus(row, status) {
  return run(async () => {
    await api('/appointments/' + row.id + '/status', 'PATCH', { status })
    await refresh()
  }, 'Статус обновлён.')
}

function saveCategory() {
  return run(async () => {
    const { id, name, description } = draftCategory
    await api('/catalog/categories' + (id ? '/' + id : ''), id ? 'PUT' : 'POST', { name, description })
    Object.assign(draftCategory, { id: null, name: '', description: '' })
    await refresh()
  }, 'Категория сохранена.')
}

function saveService() {
  return run(async () => {
    const { id, ...form } = draftService
    await api('/catalog/services' + (id ? '/' + id : ''), id ? 'PUT' : 'POST', form)
    Object.assign(draftService, newService())
    await refresh()
  }, 'Услуга сохранена.')
}

function remove(item, collection) {
  if (!window.confirm('Удалить «' + item.name + '»?')) return
  return run(async () => {
    await api('/catalog/' + collection + '/' + item.id, 'DELETE')
    if (collection === 'categories' && draftCategory.id === item.id)
      Object.assign(draftCategory, { id: null, name: '', description: '' })
    if (collection === 'services' && draftService.id === item.id)
      Object.assign(draftService, newService())
    await refresh()
  }, 'Запись удалена.')
}

function issue() {
  return run(async () => {
    await api('/invoices', 'POST', { appointmentId: Number(billFor.value) })
    billFor.value = ''
    await refresh()
  }, 'Счёт выставлен клиенту.')
}

function pay() {
  return run(async () => {
    await api('/payments', 'POST', { ...payment, invoiceId: Number(payment.invoiceId) })
    Object.assign(payment, { invoiceId: '', amount: '', method: 'CARD' })
    await refresh()
  }, 'Платёж зарегистрирован.')
}

</script>

<template>
  <header class="top">
    <div class="top-inner">
      <a class="brand" href="/" aria-label="BeautySpace, главная"><span class="mark">B</span> BeautySpace</a>
      <div v-if="user" class="account">
        <span><strong>{{ roleNames[user.role] }}</strong><small>{{ user.login }}</small></span>
        <button class="quiet" :disabled="busy" @click="signOut">Выйти</button>
      </div>
    </div>
  </header>
  <main v-if="starting || startupError" class="wrap">
    <section class="panel" aria-live="polite">
      <h1>{{ starting ? 'Запуск приложения' : 'Подключение недоступно' }}</h1>
      <p v-if="starting" role="status">Проверяем соединение с базой данных. После запуска Docker это может занять до 45 секунд…</p>
      <template v-else>
        <p class="notice error" role="alert">{{ startupError }}</p>
        <button @click="initialize">Повторить подключение</button>
      </template>
    </section>
  </main>
  <main v-else-if="!user" class="login-layout">
    <section class="intro">
      <span class="eyebrow">САЛОН КРАСОТЫ</span>
      <h1>BeautySpace</h1>
      <p>Забота о красоте начинается с удобной записи.</p><div class="intro-features"><span>Запись на услуги</span><span>Ваши мастера</span><span>История визитов</span></div>
    </section>
    <section class="panel login-card">
      <ClientRegistration v-if="registering" @registered="registrationCompleted" @cancel="switchAuthForm(false)" />
      <template v-else>
      <h2>Вход в систему</h2>
      <p v-if="message" class="notice" role="status">{{ message }}</p>
      <form class="stack" @submit.prevent="signIn">
        <label>Логин<input v-model.trim="login.login" required autocomplete="username"></label>
        <PasswordInput id="login-password" v-model="login.password" />
        <button :disabled="busy" type="submit">{{ busy ? 'Входим…' : 'Войти' }}</button>
      </form>
      <p v-if="error" class="notice error" role="alert">{{ error }}</p>
      <p class="muted">Введите логин и пароль своей учётной записи.</p>
      <button class="quiet" :disabled="busy" @click="switchAuthForm(true)">Нет аккаунта? Регистрация клиента</button>
      </template>
    </section>
  </main>
  <main v-else-if="user.role === 'ADMIN'" class="wrap">
    <AdminPanel />
  </main>
  <main v-else class="wrap workspace">
    <aside class="sidebar"><p class="sidebar-label">Личный кабинет</p>
    <nav aria-label="Разделы" class="nav">
      <button v-for="page in visiblePages" :key="page" class="tab" :class="{ selected: view === page }"
              :aria-current="view === page ? 'page' : undefined" :disabled="busy" @click="openPage(page)">{{ titles[page] }}</button>
    </nav><p class="sidebar-note">{{ roleNames[user.role] }}<br>BeautySpace · салон красоты</p></aside>
    <div class="workspace-content">
    <div class="page-heading"><h1>{{ titles[view] }}</h1><p class="muted">{{ descriptions[view] }}</p></div>
    <p v-if="busy" class="working-state" role="status">Выполняется действие…</p>
    <p v-if="!visiblePages.length" class="notice">Для вашей учётной записи отключены все разделы. Обратитесь к администратору.</p>
    <p v-if="error" class="notice error" role="alert">{{ error }}</p>
    <p v-if="message" class="notice" role="status">{{ message }}</p>

    <DashboardPanel v-if="view === 'overview'" :role="user.role" @navigate="openPage" />
    <TeamPanel v-if="view === 'team'" :manager="manager" />
    <AnalyticsPanel v-if="view === 'finance'" />
    <ExpensesPanel v-if="view === 'expenses'" />
    <template v-if="view === 'bookings'">
      <section v-if="mayBook" class="panel">
        <h2>Новая запись</h2>
        <form class="form-grid booking-form" @submit.prevent="book">
          <label v-if="manager">Клиент<select v-model="booking.clientId" required><option value="">Выберите клиента</option><option v-for="row in clients" :key="row.id" :value="row.id">{{ row.name }}</option></select></label>
          <label>Услуга<select v-model="booking.serviceId" required @change="chooseService"><option value="">Выберите услугу</option><option v-for="row in services" :key="row.id" :value="row.id">{{ row.name }} · {{ currency.format(row.price) }}</option></select></label>
          <label>Мастер<select v-model="booking.masterId" required :disabled="!booking.serviceId" @change="chooseSlot"><option value="">{{ booking.serviceId ? 'Выберите мастера' : 'Сначала выберите услугу' }}</option><option v-for="row in masters" :key="row.id" :value="row.id">{{ row.name }}</option></select></label>
          <label>Дата<input v-model="booking.date" :min="day" required type="date" @change="chooseSlot"></label>
          <label>Время<select v-model="booking.time" required :disabled="!booking.masterId"><option value="">{{ !booking.masterId ? 'Сначала выберите мастера' : slots.length ? 'Выберите время' : 'Нет доступного времени' }}</option><option v-for="slot in slots" :key="slot">{{ slot }}</option></select></label>
          <button :disabled="busy" type="submit">Записаться</button>
        </form>
        <p v-if="selectedService" class="booking-summary">{{ selectedService.name }} · {{ selectedService.durationMinutes }} мин · <strong>{{ currency.format(selectedService.price) }}</strong></p>
      </section>
      <section class="panel">
        <h2>{{ manager ? 'Записи салона' : 'Мои записи' }}</h2>
        <div class="form-grid filter-bar">
          <label>Поиск<input v-model.trim="recordSearch" type="search" placeholder="Услуга, клиент или мастер"></label>
          <label>Статус<select v-model="recordStatus"><option value="">Все статусы</option><option v-for="status in ['NEW','CONFIRMED','IN_PROGRESS','COMPLETED','CANCELLED','NO_SHOW']" :key="status" :value="status">{{ statusNames[status] }}</option></select></label>
          <label>Дата визита<input v-model="recordDate" type="date"></label>
          <button class="quiet" @click="recordSearch = ''; recordStatus = ''; recordDate = ''">Сбросить</button>
        </div>
        <div v-if="!visibleAppointments.length" class="empty-state">
          <h3>{{ recordSearch || recordStatus || recordDate ? 'Ничего не найдено' : 'Записей пока нет' }}</h3>
          <p>{{ recordSearch || recordStatus || recordDate ? 'Измените условия поиска или сбросьте фильтры.' : mayBook ? 'Выберите услугу, мастера и удобное время в форме выше.' : 'Здесь появятся назначенные вам записи.' }}</p>
        </div>
        <div v-else class="table-wrap" tabindex="0"><table>
          <thead><tr><th>Когда</th><th>Клиент</th><th>Мастер</th><th>Услуги</th><th>Статус</th><th>Действия</th></tr></thead>
          <tbody><tr v-for="row in visibleAppointments" :key="row.id">
            <td class="nowrap">{{ fmtDate(row.date) }} · {{ row.startTime.slice(0, 5) }}</td>
            <td>{{ row.clientName }}</td><td>{{ row.masterName }}</td><td>{{ row.serviceNames }}</td>
            <td><span class="pill" :class="'status-' + row.status.toLowerCase()">{{ statusNames[row.status] }}</span></td>
            <td class="actions"><button v-for="[status, label] in actions(row)" :key="status" class="quiet" :disabled="busy" @click="changeStatus(row, status)">{{ label }}</button></td>
          </tr></tbody>
        </table></div>
      </section>
    </template>

    <template v-if="view === 'catalog'">
      <section class="panel">
        <h2>Категории</h2>
        <form class="form-grid" @submit.prevent="saveCategory">
          <label>Название<input v-model.trim="draftCategory.name" required maxlength="150"></label>
          <label>Описание<input v-model.trim="draftCategory.description"></label>
          <button :disabled="busy">{{ draftCategory.id ? 'Сохранить категорию' : 'Добавить категорию' }}</button>
          <button v-if="draftCategory.id" class="quiet" type="button" @click="Object.assign(draftCategory, { id: null, name: '', description: '' })">Сбросить</button>
        </form>
        <ul class="item-list"><li v-for="row in categories" :key="row.id">
          <span>{{ row.name }}</span>
          <span class="actions"><button class="quiet" :disabled="busy" @click="Object.assign(draftCategory, row)">Изменить</button><button class="quiet danger" :disabled="busy" @click="remove(row, 'categories')">Удалить</button></span>
        </li></ul>
      </section>
      <section class="panel">
        <h2>Услуги</h2>
        <form class="form-grid" @submit.prevent="saveService">
          <label>Название<input v-model.trim="draftService.name" required maxlength="150"></label>
          <label>Категория<select v-model="draftService.categoryId" required><option value="">Выберите категорию</option><option v-for="row in categories" :key="row.id" :value="row.id">{{ row.name }}</option></select></label>
          <label>Цена, ₽<input v-model.number="draftService.price" required type="number" min="0" step="0.01"></label>
          <label>Длительность, мин<input v-model.number="draftService.durationMinutes" required type="number" min="1" max="720"></label>
          <label>Описание<input v-model.trim="draftService.description"></label>
          <label>Статус<select v-model="draftService.status"><option value="ACTIVE">Активна</option><option value="INACTIVE">Скрыта</option></select></label>
          <button :disabled="busy">{{ draftService.id ? 'Сохранить услугу' : 'Добавить услугу' }}</button>
          <button v-if="draftService.id" class="quiet" type="button" @click="Object.assign(draftService, newService())">Сбросить</button>
        </form>
        <ul class="item-list"><li v-for="row in services" :key="row.id">
          <span>{{ row.name }} · {{ currency.format(row.price) }} · {{ row.durationMinutes }} мин · {{ statusNames[row.status] }}</span>
          <span class="actions"><button class="quiet" :disabled="busy" @click="Object.assign(draftService, row)">Изменить</button><button class="quiet danger" :disabled="busy" @click="remove(row, 'services')">Удалить</button></span>
        </li></ul>
      </section>
    </template>

    <template v-if="view === 'invoices'">
      <section v-if="manager && can('INVOICE_WRITE') && can('BOOKING_READ')" class="panel">
        <h2>Выставление счёта</h2>
        <form class="form-grid" @submit.prevent="issue">
          <label>Завершённая запись<select v-model="billFor" required><option value="">Выберите запись</option><option v-for="row in invoiceable" :key="row.id" :value="row.id">№ {{ row.id }} · {{ row.clientName }} · {{ fmtDate(row.date) }}</option></select></label>
          <button :disabled="busy || !invoiceable.length">Выставить счёт</button>
        </form>
      </section>
      <section class="panel">
        <h2>{{ manager ? 'Счета клиентов' : 'Мои счета' }}</h2>
        <p v-if="!invoices.length" class="muted">Счетов пока нет.</p>
        <div v-else class="table-wrap" tabindex="0"><table>
          <thead><tr><th>Номер</th><th>Дата</th><th class="numeric">К оплате</th><th class="numeric">Оплачено</th><th class="numeric">Остаток</th></tr></thead>
          <tbody><tr v-for="row in invoices" :key="row.id">
            <td>{{ row.number }}</td><td>{{ fmtDate(row.issuedAt) }}</td><td class="numeric">{{ currency.format(row.total) }}</td>
            <td class="numeric">{{ currency.format(row.paid) }}</td><td class="numeric">{{ currency.format(row.balance) }}</td>
          </tr></tbody>
        </table></div>
      </section>
      <section v-if="manager && can('PAYMENT_WRITE')" class="panel">
        <h2>Регистрация платежа</h2>
        <form class="form-grid" @submit.prevent="pay">
          <label>Счёт<select v-model="payment.invoiceId" required><option value="">Выберите счёт</option><option v-for="row in invoices.filter(item => item.balance > 0)" :key="row.id" :value="row.id">{{ row.number }} · остаток {{ currency.format(row.balance) }}</option></select></label>
          <label>Сумма, ₽<input v-model.number="payment.amount" required type="number" min="0.01" step="0.01"></label>
          <label>Способ<select v-model="payment.method"><option value="CARD">Карта</option><option value="CASH">Наличные</option><option value="TRANSFER">Перевод</option></select></label>
          <button :disabled="busy">Зарегистрировать</button>
        </form>
      </section>
    </template>

    <section v-if="view === 'archive'" class="panel">
      <h2>Архивные записи</h2>
      <p v-if="!archived.length" class="muted">Архивных записей пока нет.</p>
      <div v-else class="table-wrap" tabindex="0"><table>
        <thead><tr><th>Дата визита</th><th>Клиент</th><th>Мастер</th><th>Услуги</th><th>Статус</th></tr></thead>
        <tbody><tr v-for="{ appointment } in archived" :key="appointment.id">
          <td>{{ fmtDate(appointment.date) }}</td><td>{{ appointment.clientName }}</td><td>{{ appointment.masterName }}</td>
          <td>{{ appointment.services }}</td><td>{{ statusNames[appointment.status] }}</td>
        </tr></tbody>
      </table></div>
    </section>
    </div>
  </main>
</template>

<script setup>
import { computed, onMounted, reactive, ref } from 'vue'
import { api } from './api.js'

const props = defineProps({ manager: Boolean })
const today = new Intl.DateTimeFormat('sv-SE', { timeZone: 'Europe/Moscow' }).format(new Date())
const monthEnd = new Date(today + 'T12:00:00Z')
monthEnd.setUTCDate(monthEnd.getUTCDate() + 30)
const range = reactive({ from: today, to: monthEnd.toISOString().slice(0, 10) })
const shifts = ref([])
const masters = ref([])
const services = ref([])
const assignments = reactive({})
const busy = ref(false)
const error = ref('')
const message = ref('')
const masterFilter = ref('')
const filtered = computed(() => shifts.value.filter(row => !masterFilter.value || row.masterId === Number(masterFilter.value)))
const shift = reactive(blankShift())
function blankShift() { return { id: null, masterId: '', date: today, start: '09:00', end: '18:00' } }

async function load() {
  shifts.value = await api('/team/schedules?' + new URLSearchParams(range))
  if (props.manager) {
    ;[masters.value, services.value] = await Promise.all([api('/team/masters'), api('/catalog/services')])
    for (const row of masters.value) assignments[row.id] = [...row.serviceIds]
  }
}
async function run(action, success = '') {
  if (busy.value) return
  busy.value = true
  error.value = ''
  message.value = ''
  try { await action(); message.value = success }
  catch (failure) { error.value = failure.message }
  finally { busy.value = false }
}
function save() {
  return run(async () => {
    const { id, ...data } = shift
    data.masterId = Number(data.masterId)
    if (data.start.length === 5) data.start += ':00'
    if (data.end.length === 5) data.end += ':00'
    await api('/team/schedules' + (id ? '/' + id : ''), id ? 'PUT' : 'POST', data)
    Object.assign(shift, blankShift())
    await load()
  }, 'Смена сохранена.')
}
function remove(row) {
  if (!confirm('Удалить смену ' + row.name + ' на ' + row.date + '?')) return
  return run(async () => { await api('/team/schedules/' + row.id, 'DELETE'); await load() }, 'Смена удалена.')
}
function saveServices(row) {
  return run(async () => {
    await api('/team/masters/' + row.id + '/services', 'PUT', { serviceIds: assignments[row.id] })
    await load()
  }, 'Услуги мастера сохранены.')
}
onMounted(() => run(load))
</script>

<template>
  <p v-if="error" class="notice error" role="alert">{{ error }}</p>
  <p v-if="message" class="notice" role="status">{{ message }}</p>
  <section class="panel">
    <h2>{{ manager ? 'Рабочие смены мастеров' : 'Мои рабочие смены' }}</h2>
    <form class="form-grid" @submit.prevent="run(load)">
      <label>С даты<input v-model="range.from" required type="date" :max="range.to"></label>
      <label>По дату<input v-model="range.to" required type="date" :min="range.from"></label>
      <label v-if="manager">Мастер<select v-model="masterFilter"><option value="">Все мастера</option><option v-for="row in masters" :key="row.id" :value="row.id">{{ row.name }}</option></select></label>
      <button :disabled="busy">Показать смены</button>
    </form>
    <p v-if="!filtered.length" class="muted admin-help">В выбранном периоде смен нет.</p>
    <div v-else class="table-wrap admin-help" tabindex="0"><table>
      <thead><tr><th>Дата</th><th>Мастер</th><th>Начало</th><th>Окончание</th><th v-if="manager">Действия</th></tr></thead>
      <tbody><tr v-for="row in filtered" :key="row.id"><td>{{ row.date.split('-').reverse().join('.') }}</td><td>{{ row.name }}</td><td>{{ row.start.slice(0,5) }}</td><td>{{ row.end.slice(0,5) }}</td>
        <td v-if="manager" class="actions"><template v-if="row.date >= today"><button class="quiet" :disabled="busy" @click="Object.assign(shift,row)">Изменить</button><button class="quiet danger" :disabled="busy" @click="remove(row)">Удалить</button></template></td>
      </tr></tbody>
    </table></div>
  </section>
  <template v-if="manager">
    <section class="panel">
      <h2>{{ shift.id ? 'Редактирование смены' : 'Новая смена' }}</h2>
      <form class="form-grid" @submit.prevent="save">
        <label>Мастер<select v-model="shift.masterId" required><option value="">Выберите мастера</option><option v-for="row in masters" :key="row.id" :value="row.id">{{ row.name }}</option></select></label>
        <label>Дата смены<input v-model="shift.date" required type="date" :min="today"></label>
        <label>Начало смены<input v-model="shift.start" required type="time"></label>
        <label>Окончание смены<input v-model="shift.end" required type="time"></label>
        <button :disabled="busy">Сохранить смену</button>
        <button v-if="shift.id" type="button" class="quiet" @click="Object.assign(shift,blankShift())">Отмена</button>
      </form>
      <p class="muted admin-help">Смены одного мастера не пересекаются. Смену с активной записью можно изменить, если время визита остаётся внутри смены.</p>
    </section>
    <section class="panel">
      <h2>Услуги мастеров</h2>
      <div class="team-grid">
        <form v-for="row in masters" :key="row.id" class="team-card" @submit.prevent="saveServices(row)">
          <h3>{{ row.name }}</h3><p class="muted">{{ row.specialization }}</p>
          <label v-for="service in services" :key="service.id" class="admin-check"><input v-model="assignments[row.id]" :value="service.id" type="checkbox">{{ service.name }}</label>
          <button :disabled="busy">Сохранить услуги</button>
        </form>
      </div>
    </section>
  </template>
</template>

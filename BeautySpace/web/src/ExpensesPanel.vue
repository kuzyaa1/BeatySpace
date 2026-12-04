<script setup>
import { onMounted, reactive, ref } from 'vue'
import { api } from './api.js'
const today = new Intl.DateTimeFormat('sv-SE', { timeZone: 'Europe/Moscow' }).format(new Date())
const range = reactive({ from: today.slice(0, 8) + '01', to: today })
const form = reactive({ date: today, amount: '', category: '', description: '' })
const rows = ref([])
const busy = ref(false)
const error = ref('')
const message = ref('')
const money = value => new Intl.NumberFormat('ru-RU', { style: 'currency', currency: 'RUB' }).format(value)

async function load() {
  rows.value = await api('/team/expenses?' + new URLSearchParams(range))
}

async function run(action) {
  if (busy.value) return
  busy.value = true
  error.value = ''
  message.value = ''
  try { await action() }
  catch (failure) { error.value = failure.message }
  finally { busy.value = false }
}

function save() {
  return run(async () => {
    await api('/expenses', 'POST', form)
    Object.assign(form, { date: today, amount: '', category: '', description: '' })
    await load()
    message.value = 'Расход зарегистрирован.'
  })
}
onMounted(() => run(load))
</script>
<template>
  <p v-if="error" class="notice error" role="alert">{{ error }}</p><p v-if="message" class="notice" role="status">{{ message }}</p>
  <section class="panel"><h2>Расход салона</h2>
    <form class="form-grid" @submit.prevent="save">
      <label>Дата<input v-model="form.date" required type="date"></label>
      <label>Сумма, ₽<input v-model.number="form.amount" required type="number" min="0.01" max="9999999999.99" step="0.01"></label>
      <label>Категория<input v-model.trim="form.category" required maxlength="150" list="expense-categories"></label>
      <datalist id="expense-categories"><option>Материалы</option><option>Аренда</option><option>Коммунальные услуги</option><option>Оборудование</option></datalist>
      <label>Описание<input v-model.trim="form.description" maxlength="2000"></label>
      <button :disabled="busy">Записать расход</button>
    </form>
  </section>
  <section class="panel"><div class="section-heading"><h2>Журнал расходов</h2><strong>{{ money(rows.reduce((sum,row)=>sum+row.amount,0)) }}</strong></div>
    <form class="form-grid" @submit.prevent="run(load)"><label>С даты<input v-model="range.from" type="date" required :max="range.to"></label><label>По дату<input v-model="range.to" type="date" required :min="range.from"></label><button class="quiet" :disabled="busy">Показать расходы</button></form>
    <p v-if="!rows.length" class="muted admin-help">В выбранном периоде расходов нет.</p>
    <div v-else class="table-wrap admin-help" tabindex="0"><table><thead><tr><th>Дата</th><th>Категория</th><th>Описание</th><th class="numeric">Сумма</th></tr></thead><tbody><tr v-for="row in rows" :key="row.id"><td>{{ row.date.split('-').reverse().join('.') }}</td><td>{{ row.category }}</td><td>{{ row.description || '—' }}</td><td class="numeric">{{ money(row.amount) }}</td></tr></tbody></table></div>
  </section>
</template>

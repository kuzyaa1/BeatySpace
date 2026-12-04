<script setup>
import { computed, onMounted, ref } from 'vue'
import { api } from './api.js'

const today = new Intl.DateTimeFormat('sv-SE', { timeZone: 'Europe/Moscow' }).format(new Date())
const from = ref(today.slice(0, 8) + '01')
const to = ref(today)
const report = ref(null)
const loading = ref(false)
const error = ref('')
const money = value => new Intl.NumberFormat('ru-RU', { style: 'currency', currency: 'RUB', maximumFractionDigits: 2 }).format(value)
const shortDate = value => value.slice(8) + '.' + value.slice(5, 7)
const maximum = computed(() => Math.max(1, ...report.value.days.flatMap(day => [day.revenue, day.expenses])))
const maxServices = computed(() => Math.max(1, ...report.value.services.map(row => row.visits)))
const points = field => report.value.days.map((day, index, days) =>
  `${44 + index * 690 / Math.max(1, days.length - 1)},${210 - 170 * day[field] / maximum.value}`).join(' ')

async function load() {
  loading.value = true
  error.value = ''
  report.value = null
  try { report.value = await api('/reports/analytics?' + new URLSearchParams({ from: from.value, to: to.value })) }
  catch (failure) { error.value = failure.message }
  finally { loading.value = false }
}

function download() {
  const rows = [['Дата', 'Выручка', 'Расходы', 'Прибыль'], ...report.value.days.map(day => [day.day, day.revenue, day.expenses, day.profit])]
  const lines = rows.map(row => row.map(value => {
    if (typeof value === 'number') return value.toFixed(2).replace('.', ',')
    return value
  }).join(';'))
  const blob = new Blob(['\ufeff' + lines.join('\r\n')], { type: 'text/csv;charset=utf-8' })
  const url = URL.createObjectURL(blob)
  const link = document.createElement('a')
  link.href = url
  link.download = `BeautySpace_${from.value}_${to.value}.csv`
  link.click()
  URL.revokeObjectURL(url)
}
onMounted(load)
</script>

<template>
  <section class="panel report-toolbar">
    <form class="form-grid" @submit.prevent="load">
      <label>С даты<input v-model="from" required type="date" :max="to"></label>
      <label>По дату<input v-model="to" required type="date" :min="from"></label>
      <button :disabled="loading">{{ loading ? 'Формирование…' : 'Сформировать отчёт' }}</button>
      <button v-if="report" type="button" class="quiet" @click="download">Скачать CSV</button>
    </form>
    <p class="muted admin-help">Выручка учитывается по проведённым платежам. Услуги — по завершённым визитам.</p>
  </section>
  <p v-if="error" class="notice error" role="alert">{{ error }}</p>
  <p v-if="loading" class="notice" role="status">Собираем показатели за выбранный период…</p>
  <template v-if="report">
    <div class="metrics">
      <section v-for="[key,label] in [['revenue','Выручка'],['expenses','Расходы'],['profit','Прибыль']]" :key="key" class="panel metric">
        <span>{{ label }}</span><strong>{{ money(report[key]) }}</strong>
      </section>
    </div>
    <div class="metrics metrics-four">
      <section class="panel metric"><span>Записей за период</span><strong>{{ report.bookings }}</strong></section>
      <section class="panel metric"><span>Завершено визитов</span><strong>{{ report.completed }}</strong></section>
      <section class="panel metric"><span>Средний платёж</span><strong>{{ money(report.averagePayment) }}</strong></section>
      <section class="panel metric"><span>Остаток по счетам периода</span><strong>{{ money(report.outstanding) }}</strong></section>
    </div>
    <div class="report-grid">
      <section class="panel">
        <div class="section-heading"><h2>Динамика финансов</h2><span class="muted">{{ shortDate(report.from) }} — {{ shortDate(report.to) }}</span></div>
        <p v-if="!report.days.length" class="muted">Финансовых операций за этот период нет.</p>
        <template v-else>
          <div class="chart-legend"><span class="legend-revenue">Выручка</span><span class="legend-expense">Расходы</span></div>
          <svg class="finance-chart" viewBox="0 0 780 250" role="img" aria-label="График выручки и расходов по дням">
            <line v-for="n in 5" :key="n" x1="44" x2="734" :y1="40+(n-1)*42.5" :y2="40+(n-1)*42.5" stroke="#e1e7e3" />
            <text x="44" y="23" class="chart-text">{{ money(maximum) }}</text>
            <polyline :points="points('revenue')" fill="none" stroke="#245b45" stroke-width="3" />
            <polyline :points="points('expenses')" fill="none" stroke="#b56a44" stroke-width="3" />
            <circle v-for="(row,i) in report.days" :key="row.day" :cx="44+i*690/Math.max(1,report.days.length-1)" :cy="210-170*row.revenue/maximum" r="4" fill="#245b45">
              <title>{{ row.day }} · выручка {{ money(row.revenue) }} · расходы {{ money(row.expenses) }}</title>
            </circle>
            <text x="44" y="240" class="chart-text">{{ shortDate(report.days[0].day) }}</text>
            <text x="734" y="240" text-anchor="end" class="chart-text">{{ shortDate(report.days.at(-1).day) }}</text>
          </svg>
        </template>
      </section>
      <section class="panel">
        <h2>Популярные услуги</h2>
        <p v-if="!report.services.length" class="muted">За период ещё нет завершённых услуг.</p>
        <div v-for="row in report.services" :key="row.id" class="service-bar">
          <div><span>{{ row.name }}</span><strong>{{ row.visits }}</strong></div>
          <progress :value="row.visits" :max="maxServices" :aria-label="row.name + ', визитов'" />
          <small class="muted">Стоимость оказанных услуг {{ money(row.amount) }}</small>
        </div>
        <p class="muted admin-help">Завершено {{ report.completionRate }}% записей. Отмены и неявки — {{ report.cancelled }}.</p>
      </section>
    </div>
    <section class="panel">
      <h2>Финансовые операции по дням</h2>
      <p v-if="!report.days.length" class="muted">Нет данных за выбранный период.</p>
      <div v-else class="table-wrap" tabindex="0"><table>
        <thead><tr><th>Дата</th><th class="numeric">Выручка</th><th class="numeric">Расходы</th><th class="numeric">Прибыль</th></tr></thead>
        <tbody><tr v-for="row in report.days" :key="row.day"><td>{{ shortDate(row.day) }}</td><td class="numeric">{{ money(row.revenue) }}</td><td class="numeric">{{ money(row.expenses) }}</td><td class="numeric">{{ money(row.profit) }}</td></tr></tbody>
      </table></div>
    </section>
  </template>
</template>

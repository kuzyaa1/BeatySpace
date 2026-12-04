<script setup>
import { computed, onMounted, ref } from 'vue'
import { api } from './api.js'
const props = defineProps({ role: String })
const emit = defineEmits(['navigate'])
const rows = ref([])
const invoices = ref([])
const error = ref('')
const loading = ref(true)
const today = new Intl.DateTimeFormat('sv-SE', { timeZone: 'Europe/Moscow' }).format(new Date())
const todayRows = computed(() => rows.value.filter(row => row.date === today && !['CANCELLED','NO_SHOW'].includes(row.status)))
const upcoming = computed(() => rows.value.filter(row => row.date >= today && ['NEW','CONFIRMED','IN_PROGRESS'].includes(row.status))
  .sort((a,b) => (a.date+a.startTime).localeCompare(b.date+b.startTime)))
const unpaid = computed(() => invoices.value.reduce((sum,row) => sum+row.balance,0))
const money = value => new Intl.NumberFormat('ru-RU', { style:'currency', currency:'RUB', maximumFractionDigits:2 }).format(value)
const names = { CLIENT:'Ваш следующий визит', MASTER:'Ближайшие записи', MANAGER:'Салон сегодня' }
onMounted(async () => {
  try { rows.value=await api('/appointments'); if(props.role!=='MASTER') invoices.value=await api('/invoices') }
  catch(failure){error.value=failure.message}
  finally{loading.value=false}
})
</script>
<template>
  <p v-if="error" class="notice error" role="alert">{{ error }}</p>
  <p v-if="loading" class="notice" role="status">Загружаем обзор…</p>
  <template v-else-if="!error">
    <section class="welcome-card">
      <div><span class="eyebrow">BEAUTYSPACE</span><h2>{{ names[role] }}</h2><p>Всё, что нужно для {{ role==='CLIENT' ? 'вашего визита в салон' : 'организации рабочего дня' }}.</p></div>
      <button @click="emit('navigate','bookings')">{{ role==='CLIENT' ? 'Записаться на услугу' : 'Открыть записи' }}</button>
    </section>
    <div class="metrics">
      <section class="panel metric"><span>Записей на сегодня</span><strong>{{ todayRows.length }}</strong></section>
      <section class="panel metric"><span>Предстоящих визитов</span><strong>{{ upcoming.length }}</strong></section>
      <section class="panel metric"><span>{{ role==='MASTER' ? 'Завершено визитов' : 'Остаток по счетам' }}</span><strong>{{ role==='MASTER' ? rows.filter(row=>row.status==='COMPLETED').length : money(unpaid) }}</strong></section>
    </div>
    <section class="panel">
      <div class="section-heading"><h2>Ближайшие визиты</h2><button class="quiet" @click="emit('navigate','bookings')">Все записи</button></div>
      <div v-if="!upcoming.length" class="empty-state"><span class="empty-symbol">◇</span><h3>Предстоящих записей нет</h3><p>{{ role==='CLIENT' ? 'Выберите услугу и удобное время в разделе «Записи».' : 'Здесь появятся ближайшие записи клиентов.' }}</p></div>
      <div v-else class="visit-grid">
        <article v-for="row in upcoming.slice(0,4)" :key="row.id" class="visit-card">
          <span class="visit-date">{{ row.date.split('-').reverse().join('.') }} · {{ row.startTime.slice(0,5) }}</span>
          <h3>{{ row.serviceNames }}</h3><p>{{ role==='MASTER' ? row.clientName : row.masterName }}</p><strong>{{ money(row.totalPrice) }}</strong>
        </article>
      </div>
    </section>
  </template>
</template>

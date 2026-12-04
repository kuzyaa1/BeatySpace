<script setup>
import { reactive, ref } from 'vue'
import { api } from './api.js'
import PasswordInput from './PasswordInput.vue'

const emit = defineEmits(['registered', 'cancel'])
const form = reactive({ login: '', firstName: '', lastName: '', email: '', phone: '', password: '', passwordConfirmation: '' })
const busy = ref(false)
const error = ref('')

async function register() {
  if (busy.value) return
  error.value = ''
  if (form.password !== form.passwordConfirmation) {
    error.value = 'Пароль и подтверждение не совпадают.'
    return
  }
  busy.value = true
  try {
    const result = await api('/auth/register', 'POST', form)
    form.password = ''
    form.passwordConfirmation = ''
    emit('registered', result.login)
  } catch (failure) { error.value = failure.message }
  finally { busy.value = false }
}
</script>

<template>
  <h2>Регистрация клиента</h2>
  <p class="muted">Создайте личный кабинет для записи на услуги и просмотра своих счетов.</p>
  <form class="stack" @submit.prevent="register">
    <div class="form-grid">
      <label>Имя<input v-model.trim="form.firstName" required maxlength="100" autocomplete="given-name"></label>
      <label>Фамилия<input v-model.trim="form.lastName" required maxlength="100" autocomplete="family-name"></label>
    </div>
    <label>Электронная почта<input v-model.trim="form.email" required type="email" maxlength="254" autocomplete="email"></label>
    <label>Телефон<input v-model.trim="form.phone" required type="tel" maxlength="30" autocomplete="tel" placeholder="+7 900 123-45-67"></label>
    <label>Логин<input v-model.trim="form.login" required minlength="3" maxlength="100" pattern="[A-Za-z0-9._-]{3,100}" autocomplete="username" aria-describedby="registration-login-help"></label>
    <small id="registration-login-help" class="form-help">От 3 символов: латинские буквы, цифры, точка, дефис и подчёркивание.</small>
    <PasswordInput id="registration-password" v-model="form.password" autocomplete="new-password" :minlength="8" describedby="registration-password-help" />
    <small id="registration-password-help" class="form-help">Не менее 8 символов.</small>
    <PasswordInput id="registration-password-confirmation" v-model="form.passwordConfirmation" label="Повторите пароль" toggle-name="подтверждение пароля" autocomplete="new-password" :minlength="8" />
    <p v-if="error" class="notice error" role="alert">{{ error }}</p>
    <button :disabled="busy" type="submit">{{ busy ? 'Создание аккаунта…' : 'Зарегистрироваться' }}</button>
    <button :disabled="busy" class="quiet" type="button" @click="emit('cancel')">Уже есть аккаунт? Войти</button>
  </form>
</template>

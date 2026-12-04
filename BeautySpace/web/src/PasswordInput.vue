<script setup>
import { ref } from 'vue'

defineProps({
  modelValue: { type: String, default: '' },
  id: { type: String, required: true },
  label: { type: String, default: 'Пароль' },
  toggleName: { type: String, default: 'пароль' },
  autocomplete: { type: String, default: 'current-password' },
  minlength: { type: Number, default: undefined },
  maxlength: { type: Number, default: 200 },
  describedby: { type: String, default: undefined },
})
defineEmits(['update:modelValue'])
const visible = ref(false)
</script>

<template>
  <div class="password-control">
    <label :for="id">{{ label }}</label>
    <div class="password-input">
      <input :id="id" :value="modelValue" :type="visible ? 'text' : 'password'" required
             :autocomplete="autocomplete" :minlength="minlength" :maxlength="maxlength"
             :aria-describedby="describedby" @input="$emit('update:modelValue', $event.target.value)">
      <button class="password-toggle" type="button" :aria-controls="id" :aria-pressed="visible"
              :aria-label="(visible ? 'Скрыть ' : 'Показать ') + toggleName"
              @click="visible = !visible">{{ visible ? 'Скрыть' : 'Показать' }}</button>
    </div>
  </div>
</template>

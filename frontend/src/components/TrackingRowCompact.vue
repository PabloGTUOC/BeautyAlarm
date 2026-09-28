<script setup lang="ts">
import { computed } from 'vue'
import { daysToGo } from '../today'
import type { TrackingEntry } from '../types'

/**
 * A tracked routine that is not due for a while (G51).
 *
 * Deliberately quieter than TrackingRow: one line, no large figure, no tinted
 * surface. It is on the screen so you know it exists and is being counted, not
 * because it wants anything from you today.
 */
const props = defineProps<{ entry: TrackingEntry; busy: boolean }>()
const emit = defineEmits<{ done: [] }>()

const left = computed(() => daysToGo(props.entry))

/** Counts down, not up. Elapsed days are the useful number when something is
 *  due; remaining days are the useful number when it is not. */
const when = computed(() => {
  if (left.value === null) return 'not recorded yet'
  if (left.value === 0) return 'due today'
  return left.value === 1 ? '1 day to go' : `${left.value} days to go`
})
</script>

<template>
  <div class="row-compact">
    <span class="name">{{ entry.routine.name }}</span>
    <span class="when">{{ when }}</span>
    <!-- Still actionable: you might get a haircut early. -->
    <button
      class="btn btn-small"
      :disabled="busy"
      :aria-label="`Mark ${entry.routine.name} done`"
      @click="emit('done')"
    >
      Done
    </button>
  </div>
</template>

<style scoped>
.row-compact {
  display: flex;
  align-items: center;
  gap: 0.625rem;
  padding: 0.25rem 0.5rem 0.25rem 0.875rem;
  border-bottom: 1px solid var(--border);
}
.row-compact:last-child { border-bottom: 0; }

.name {
  flex: 1;
  min-width: 0;
  font-size: 0.9375rem;
  overflow-wrap: anywhere;
}

.when {
  flex: none;
  font-size: 0.8125rem;
  color: var(--text-muted);
  font-variant-numeric: tabular-nums;
}

/* Quieter, not smaller. Compact here means one line instead of a three-line
   card; the target still clears 44px, because a control you cannot hit
   half-awake is not a saving (PRODUCT.md, G38). */
.btn-small {
  flex: none;
  padding: 0.2rem 0.7rem;
  font-size: 0.8125rem;
  font-weight: 550;
  background: transparent;
  color: var(--text-muted);
}
.btn-small:hover { background: var(--surface-alt); color: var(--text); }
</style>

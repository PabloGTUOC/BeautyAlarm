import { afterEach, expect, it, vi } from 'vitest'
import { api } from '../api'
import { collectExport } from '../export'
import type { DailyLog } from '../types'

afterEach(() => vi.restoreAllMocks())

it('exports every log, not just the first page', async () => {
  const logs = Array.from({ length: 1203 }, (_, id) => ({ id }) as DailyLog)
  vi.spyOn(api, 'productsPage').mockResolvedValue([])
  vi.spyOn(api, 'routinesPage').mockResolvedValue([])
  vi.spyOn(api, 'logsPage').mockImplementation(async (skip, limit) =>
    logs.slice(skip, skip + limit)
  )
  const file = await collectExport()
  expect(file.logs).toEqual(logs)
  expect([file.format, file.version]).toEqual(['beautyalarm-web', 1])
})

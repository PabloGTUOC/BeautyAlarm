import { api } from './api'
import type { DailyLog, Product, Routine } from './types'

/**
 * Everything the signed-in person owns, for the iPhone app to import (G53).
 * `ios/BeautyAlarmCore/.../WebExport.swift` reads this, so a change here needs a
 * new version number and a change there.
 */
export interface ExportFile {
  format: 'beautyalarm-web'
  version: 1
  products: Product[]
  routines: Routine[]
  logs: DailyLog[]
}

const PAGE = 500

/** The list endpoints return 100 rows unless asked, which would silently drop
 *  most of a year of history. */
async function all<T>(page: (skip: number, limit: number) => Promise<T[]>): Promise<T[]> {
  const rows: T[] = []
  for (;;) {
    const next = await page(rows.length, PAGE)
    rows.push(...next)
    if (next.length < PAGE) return rows
  }
}

export async function collectExport(): Promise<ExportFile> {
  const [products, routines, logs] = await Promise.all([
    all(api.productsPage),
    all(api.routinesPage),
    all(api.logsPage)
  ])
  return { format: 'beautyalarm-web', version: 1, products, routines, logs }
}

/** The share sheet where there is one, because an installed iOS web app cannot
 *  reliably download a file. Otherwise an ordinary download. */
export async function saveExport(data: ExportFile): Promise<void> {
  const file = new File([JSON.stringify(data)], 'beautyalarm-export.json', {
    type: 'application/json'
  })
  if (navigator.canShare?.({ files: [file] })) {
    try {
      await navigator.share({ files: [file] })
      return
    } catch (err) {
      // Closing the sheet is a choice, not a failure.
      if (err instanceof DOMException && err.name === 'AbortError') return
    }
  }
  const url = URL.createObjectURL(file)
  const link = document.createElement('a')
  link.href = url
  link.download = file.name
  link.click()
  setTimeout(() => URL.revokeObjectURL(url), 60_000)
}

/**
 * cmux "shared sizing": while a client reports its own grid size along with a
 * terminal replay, cmux lays the terminal out at that size, so the text
 * reflows to the client's width instead of being squeezed. cmux clamps reports
 * to the limits below and forgets a report a few seconds after the client
 * stops sending it.
 */
export interface PhoneGrid {
  columns: number;
  rows: number;
}

/** The size report to attach to a replay for a view of viewW x viewH. */
export interface ViewportReport {
  client_id: string;
  viewport_columns: number;
  viewport_rows: number;
  device_kind: string;
  device_name: string;
}

export const MIN_REPORT_COLUMNS: number = 20;
export const MAX_REPORT_COLUMNS: number = 300;
export const MIN_REPORT_ROWS: number = 5;
export const MAX_REPORT_ROWS: number = 120;

/**
 * The grid that fills a view at a font size. cellW and cellH are the pixel
 * size of one terminal cell at that font.
 */
export function phoneGrid(viewW: number, viewH: number, cellW: number, cellH: number): PhoneGrid {
  const safeW = Math.max(1, cellW);
  const safeH = Math.max(1, cellH);
  const grid: PhoneGrid = {
    columns: clamp(Math.floor(viewW / safeW), MIN_REPORT_COLUMNS, MAX_REPORT_COLUMNS),
    rows: clamp(Math.floor(viewH / safeH), MIN_REPORT_ROWS, MAX_REPORT_ROWS)
  };
  return grid;
}

/** True when the connected cmux accepts size reports. */
export function supportsSharedSizing(capabilities: string[]): boolean {
  return capabilities.indexOf('terminal.shared_sizing.v1') >= 0;
}

/** Builds the report sent with every replay while phone-width mode is on. */
export function viewportReport(clientId: string, grid: PhoneGrid, deviceName: string): ViewportReport {
  const report: ViewportReport = {
    client_id: clientId,
    viewport_columns: grid.columns,
    viewport_rows: grid.rows,
    device_kind: 'phone',
    device_name: deviceName
  };
  return report;
}

function clamp(value: number, low: number, high: number): number {
  return Math.min(high, Math.max(low, value));
}

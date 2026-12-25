import zlib from 'node:zlib';

const VIEW_FIELDS_APART = new Set(['title', 'subtitle', 'usage', 'you', 't3', 'unread']);
const ROW_FIELDS_APART = new Set(['title', 'answer', 'context', 'working', 'reply']);
const ROWS_START = '"rows":[';
const PING = ': ping\n\n';

function isObject(value) {
  return value !== null && typeof value === 'object' && !Array.isArray(value);
}

function openParts(object, apart) {
  const fields = Object.entries(object).filter(([, value]) => value !== undefined);
  const together = fields.filter(([key]) => !apart.has(key));
  const parts = [JSON.stringify(Object.fromEntries(together)).slice(0, -1)];
  let needsComma = together.length > 0;
  for (const [key, value] of fields) {
    if (!apart.has(key)) continue;
    parts.push(`${needsComma ? ',' : ''}${JSON.stringify(key)}:${JSON.stringify(value)}`);
    needsComma = true;
  }
  return { parts, needsComma };
}

function rowParts(row) {
  if (!isObject(row)) return [JSON.stringify(row)];
  const { parts } = openParts(row, ROW_FIELDS_APART);
  parts[parts.length - 1] += '}';
  return parts;
}

export function viewParts(view) {
  if (!isObject(view) || !Array.isArray(view.rows)) return [JSON.stringify(view)];
  const { rows, ...rest } = view;
  const { parts, needsComma } = openParts(rest, VIEW_FIELDS_APART);
  parts.push(`${needsComma ? ',' : ''}${ROWS_START}`);
  let wasSame = false;
  rows.forEach((row, index) => {
    const comma = index > 0 ? ',' : '';
    const isSame = row?.kind === 'same';
    if (isSame && wasSame) {
      parts[parts.length - 1] += comma + JSON.stringify(row);
    } else {
      const [first, ...others] = rowParts(row);
      parts.push(comma + first, ...others);
    }
    wasSame = isSame;
  });
  parts.push(']}');
  return parts;
}

function parsed(json) {
  try {
    return JSON.parse(json);
  } catch {
    return undefined;
  }
}

export class PhoneStream {
  #res;
  #gzip;
  #packed = [];

  constructor(res, { gzip }) {
    this.#res = res;
    if (!gzip) return;
    this.#gzip = zlib.createGzip({ flush: zlib.constants.Z_FULL_FLUSH });
    this.#gzip.on('data', (piece) => this.#packed.push(piece));
    this.#gzip.on('end', () => {
      this.#sendPacked();
      res.end();
    });
  }

  sendView(view) {
    this.#sendEvent(viewParts(view));
  }

  sendViewJson(json) {
    const view = parsed(json);
    this.#sendEvent(view === undefined ? [json] : viewParts(view));
  }

  ping() {
    this.#write([PING]);
  }

  end() {
    if (this.#gzip) this.#gzip.end();
    else if (!this.#res.writableEnded) this.#res.end();
  }

  #sendPacked() {
    if (this.#packed.length > 0) this.#res.write(Buffer.concat(this.#packed.splice(0)));
  }

  #sendEvent(parts) {
    const [first, ...others] = parts;
    const event = [`data: ${first}`, ...others];
    event[event.length - 1] += '\n\n';
    this.#write(event);
  }

  #write(parts) {
    if (this.#res.writableEnded || this.#gzip?.writableEnded) return;
    if (!this.#gzip) {
      this.#res.write(parts.join(''));
      return;
    }
    const last = parts.length - 1;
    parts.forEach((part, index) => {
      this.#gzip.write(part, index === last ? () => this.#sendPacked() : undefined);
    });
  }
}

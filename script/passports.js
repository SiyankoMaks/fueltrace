import { createHash } from 'node:crypto';
import { readFile } from 'node:fs/promises';

const dataDirectory = new URL('../data/', import.meta.url);

export async function verifyPdf(path, expectedHash) {
  if (!/^passports\/(?:scenarios\/)?[A-Z0-9-]+\.pdf$/.test(path)) return { status: 'ReadError' };

  let bytes;
  try {
    bytes = await readFile(new URL(path, dataDirectory));
  } catch (error) {
    return { status: error.code === 'ENOENT' ? 'MissingFile' : 'ReadError' };
  }
  const sha256 = `0x${createHash('sha256').update(bytes).digest('hex')}`;
  if (sha256 !== expectedHash) return { status: 'HashMismatch', sha256 };
  return { status: 'Verified', sha256, bytes };
}

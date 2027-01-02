import { readFileSync, writeFileSync } from 'node:fs';
import { join } from 'node:path';
import { gzipSync } from 'node:zlib';
import react from '@vitejs/plugin-react';
import { defineConfig, type Plugin } from 'vite';
import { version } from '../server/src/version.ts';

/** Puts a .gz beside each file that gains from it, for the server to send as it is. */
const compress: Plugin = {
  name: 'compress', apply: 'build',
  writeBundle(o, files) {
    for (const name of Object.keys(files)) if (/\.(js|css|html|svg)$/.test(name)) writeFileSync(join(o.dir!, `${name}.gz`), gzipSync(readFileSync(join(o.dir!, name)), { level: 9 }));
  },
};
export default defineConfig({ plugins: [react(), compress], define: { __VERSION__: JSON.stringify(version) }, server: { proxy: { '/api': 'http://localhost:8080' } } });

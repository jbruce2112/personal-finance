// The iPhone app's pages: a fingerprint on each, so one it already has isn't sent again, and many in one request.
import { createHash } from 'node:crypto';
import type { FastifyInstance } from 'fastify';
import { body } from './http.js';

const RANGE = '(1m|6m|ytd|1y|5y|all)';
/** What a page is, and all that can be asked for in one request. */
const PAGE = new RegExp(`^/(overview\\?range=${RANGE}|retirement|cash|holdings|checkin|changes\\?by=(month|year)|accounts/\\d+(\\?range=${RANGE})?)$`);
const tagOf = (text: string) => createHash('sha256').update(text).digest('base64url').slice(0, 22);

/** Call this before the answers are compressed, because a tag is of the text itself. */
export function pageRoutes(app: FastifyInstance) {
  app.addHook('onSend', async (req, reply, payload) => {
    if (req.method !== 'GET' || reply.statusCode !== 200 || typeof payload !== 'string' || !req.url.startsWith('/api/') || !PAGE.test(req.url.slice(4))) return payload;
    const tag = `"${tagOf(payload)}"`;
    reply.header('etag', tag);
    if (!req.headers['if-none-match']?.includes(tag)) return payload;
    reply.code(304);
    return '';
  });

  const page = { type: 'object', additionalProperties: false, required: ['path'], properties: { path: { type: 'string', maxLength: 100 }, tag: { type: 'string', maxLength: 64 } } };
  app.post('/api/pages', body({ pages: { type: 'array', maxItems: 100, items: page } }, ['pages']), async (req) => {
    // Each page is fetched as the caller, so its own sign-in check runs. Uncompressed, to go into this answer.
    const { authorization, cookie } = req.headers, headers = { ...(authorization && { authorization }), ...(cookie && { cookie }) };
    const pages: { path: string; tag?: string; body?: string; status?: number }[] = [];
    for (const { path, tag } of (req.body as { pages: { path: string; tag?: string }[] }).pages) {
      if (!PAGE.test(path)) { pages.push({ path, status: 400 }); continue; }
      const r = await app.inject({ method: 'GET', url: `/api${path}`, headers });
      if (r.statusCode !== 200) { pages.push({ path, status: r.statusCode }); continue; }
      const now = tagOf(r.body);
      pages.push({ path, tag: now, ...(now !== tag && { body: r.body }) });
    }
    return { pages };
  });
}

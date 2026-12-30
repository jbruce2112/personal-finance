export class HttpError extends Error { constructor(public statusCode: number, m: string) { super(m); } }
export const body = (properties: Record<string, unknown>, required: string[] = []) => ({ schema: { body: { type: 'object', properties, required, additionalProperties: false } } });

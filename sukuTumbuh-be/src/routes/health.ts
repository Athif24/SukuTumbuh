import { Hono } from 'hono';

const healthRoute = new Hono();

healthRoute.get('/health', (c) => c.json({ status: 'ok' }));

export default healthRoute;

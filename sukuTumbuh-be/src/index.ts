import { Hono } from 'hono';
import { logger } from 'hono/logger';

import { errorHandler } from './middleware/error-handler';
import healthRoute from './routes/health';

const app = new Hono();

app.use('*', logger());
app.onError(errorHandler);

app.route('/', healthRoute);

export default app;

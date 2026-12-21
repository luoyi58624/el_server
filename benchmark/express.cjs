'use strict';

const express = require('express');
const app = express();
const data = { id: 42, name: 'el', active: true };
const pass = (req, res, next) => next();

// Keep dynamic responses comparable: el_server does not generate ETags here.
app.disable('etag');
app.disable('x-powered-by');
app.get('/text', (req, res) => res.type('text').send('hello'));
app.get('/json', (req, res) => res.json(data));
app.post('/echo', express.json({ limit: '1mb' }), (req, res) => res.json(req.body));
app.get('/users/:id', (req, res) => res.type('text').send(req.params.id));
app.get('/mw', ...Array(10).fill(pass), (req, res) => res.type('text').send('hello'));

for (let i = 1; i <= Number(process.argv[2]); i++) {
  const value = String(i);
  app.get('/items/' + value, (req, res) => res.type('text').send(value));
}
const server = app.listen(0, '127.0.0.1', () => console.log(server.address().port));

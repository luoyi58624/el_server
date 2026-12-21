// Same GET /text, either a handler or a response registered once at startup.
const server = Bun.serve({
  hostname: '127.0.0.1',
  port: 0,
  development: false,
  routes: {
    '/text': process.argv[2] === 'static' ? new Response('hello') : () => new Response('hello'),
  },
});
console.log(server.port);

import { createServer } from 'node:http'
import { spawn } from 'node:child_process'
import { once } from 'node:events'

// Only public test keys and transient listener addresses use the local broker.
const [android, ios] = process.argv.slice(2)
if (!/^emulator-\d+$/.test(android) || !/^[\da-f-]{36}$/i.test(ios)) {
  throw new Error('Expected Android emulator ID and iOS simulator UUID')
}
const peers = new Map()
const routes = new Map([['/ios','/android']])
for (let i=0; i<7; i++) routes.set('/listen'+i, '/connect'+i)
const started = Promise.withResolvers()
const broker = createServer(async (req, res) => {
  const path = req.url
  const other = routes.get(path) ?? [...routes].find(([,v])=>v===path)?.[0]
  if (!other || req.method !== 'POST' || peers.has(path)) {
    res.writeHead(400).end()
    return
  }
  let value = ''
  for await (const part of req) {
    value += part
    if (value.length > 128) {
      res.writeHead(413).end()
      return
    }
  }
  if (path === '/android') started.resolve()
  const waiting = peers.get(other)
  if (!waiting) {
    peers.set(path, {value,res})
    return
  }
  peers.delete(other)
  waiting.res.end(value)
  res.end(waiting.value)
})
broker.listen(0,'127.0.0.1')
await once(broker,'listening')
const children = []
function test(device) {
  const child = spawn('flutter',['test','--no-pub','integration_test/ledger_pair_test.dart',
    '-d', device, '--dart-define=PAIR_TEST_PORT='+broker.address().port,'-r','expanded'],
    {cwd:new URL('../mobile/',import.meta.url),stdio:'inherit'})
  children.push(child)
  return once(child,'exit').then(([code])=>{
    if(code!==0) throw new Error('Device test failed on '+device)
  })
}
try {
  const first=test(android)
  await Promise.race([started.promise,first.then(()=>{throw new Error('No Android participant')})])
  await Promise.all([first,test(ios)])
  console.log('Both platforms verified conflict cancellation, retry, selected amounts, deletion, idle reconnect and revocation')
} finally {
  for(const child of children) if(child.exitCode===null) child.kill()
  broker.closeAllConnections()
  broker.close()
}

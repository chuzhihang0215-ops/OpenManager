import {Client, StreamableHTTPClientTransport} from '@modelcontextprotocol/client';
for (const mode of [undefined, {pin: '2026-07-28'}]) {
  const c = new Client({name: 'test', version: '1'}, mode && {versionNegotiation: {mode}});
  await c.connect(new StreamableHTTPClientTransport(new URL('http://127.0.0.1:38765/mcp'), {requestInit: {headers: {Authorization: 'Bearer full'}}}));
  const tools = (await c.listTools()).tools, r = await c.callTool({name: 'file_list', arguments: {path: '/sdcard/om_mcp'}}), i = await c.callTool({name: 'screen_capture', arguments: {}});
  console.log('PASS  official client', JSON.stringify(mode), JSON.stringify(c.getServerVersion?.()), tools.length, 'tools', r.content[0].text.length, i.content[0].type, i.content[0].mimeType);
  await c.close();
}

(async () => {
  terminal.reset();
  const events={inputs:[],sizes:[],titles:[],urls:[]};
  window.tsBridge={input:data=>events.inputs.push(data),resize:(cols,rows)=>events.sizes.push([+cols,+rows]),title:value=>events.titles.push(value),openURL:value=>events.urls.push(value),ready:()=>{}};
  await window.configure({fontFamily:'monospace',fontSize:16,theme:{background:'#16161e',foreground:'#c0caf5'},palette:[],cursorBlink:true,cursorStyle:'bar'});
  window.feed(btoa(String.fromCharCode(...new TextEncoder().encode('\u001b[31m你好 Tailscale\u001b[0m\r\n\u001b]0;Remote test\u0007'))));
  await new Promise(resolve=>terminal.write('',resolve));
  const text=terminal.buffer.active.getLine(0).translateToString(true);
  if(text!=='你好 Tailscale')throw Error('UTF-8/ANSI rendering failed: '+text);
  if(terminal.buffer.active.getLine(0).getCell(0).getFgColor()!==1)throw Error('ANSI foreground was not applied');
  window.pasteText('echo 测试\n');
  if(new TextDecoder().decode(Uint8Array.from(atob(events.inputs[0]),c=>c.charCodeAt(0)))!=='echo 测试\r')throw Error('UTF-8 terminal input failed');
  terminal.select(0,0,14);
  if(window.copySelection()!=='你好 Tailscale')throw Error('copy selection failed');
  await window.configure({fontFamily:'monospace',fontSize:18,theme:{background:'#fafafa',foreground:'#242424'},palette:['#123456','#ab1234'],cursorBlink:false,cursorStyle:'underline'});
  if(terminal.options.theme.red!=='#ab1234'||terminal.options.theme.background!=='#fafafa'||terminal.options.fontSize!==18||terminal.options.cursorStyle!=='underline')throw Error('theme/font configuration failed');
  if(!events.titles.includes('Remote test')||events.sizes.length<1)throw Error('title/resize bridge failed');
  return {passed:7,text,cols:terminal.cols,rows:terminal.rows,title:events.titles[0],inputUTF8:true,theme:terminal.options.theme.background};
})();

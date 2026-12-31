// Depois de alterar um .js: acusa erro de escrita na hora
import {spawnSync} from 'node:child_process'; import fs from 'node:fs';
let f='';try{f=JSON.parse(fs.readFileSync(0,'utf8')).tool_input?.file_path||''}catch{}
if(!/\.m?js$/.test(f)||/\.min\.js$/.test(f)||!fs.existsSync(f))process.exit(0);
const r=spawnSync('node',['--check',f],{encoding:'utf8'});if(r.status){console.error('Erro de escrita:\n'+r.stderr);process.exit(2)}

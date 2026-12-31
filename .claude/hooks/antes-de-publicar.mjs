// Antes de git commit ou git push: barra dado pessoal, chave e arquivo .js com erro de escrita. Sair com 2 impede o comando.
import {execFileSync,spawnSync} from 'node:child_process'; import fs from 'node:fs'; import path from 'node:path';
let c='';try{c=JSON.parse(fs.readFileSync(0,'utf8')).tool_input?.command||''}catch{}
if(!/\bgit\b[^|;&\n]*\b(commit|push)\b/.test(c))process.exit(0);
const R=process.env.CLAUDE_PROJECT_DIR&&fs.existsSync(path.join(process.env.CLAUDE_PROJECT_DIR,'testes/dados-pessoais.mjs'))?process.env.CLAUDE_PROJECT_DIR:path.resolve(import.meta.dirname,'../..'),E=[];
const d=spawnSync('node',[path.join(R,'testes/dados-pessoais.mjs')],{encoding:'utf8'});if(d.status!==0)E.push(d.stderr||'A conferência de dados pessoais não rodou.');
for(const f of execFileSync('git',['-C',R,'ls-files','-z','-co','--exclude-standard'],{encoding:'utf8'}).split('\0').filter(f=>/\.m?js$/.test(f)&&!/\.min\.js$/.test(f)&&fs.existsSync(path.join(R,f)))){const x=spawnSync('node',['--check',path.join(R,f)],{encoding:'utf8'});if(x.status)E.push('Erro de escrita em '+f+':\n'+x.stderr.split('\n').slice(0,5).join('\n'))}
if(E.length){console.error(E.join('\n\n')+'\n\nNada foi enviado. Tire o dado do arquivo e, se já estiver em um commit não enviado, refaça esse commit. Não contorne esta trava.');process.exit(2)}

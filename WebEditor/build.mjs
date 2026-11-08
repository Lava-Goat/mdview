// SPDX-License-Identifier: AGPL-3.0-or-later
// Copyright © 2026 Lava Goat Software
import {build} from 'esbuild';
import {mkdir,copyFile,readdir,readFile,writeFile} from 'node:fs/promises';
await mkdir('dist',{recursive:true});
await build({entryPoints:['src/editor.js'],bundle:true,minify:true,legalComments:'linked',outfile:'dist/editor.js',target:['safari17'],format:'iife'});
await Promise.all(['editor.css','index.html'].map(name=>copyFile(`src/${name}`,`dist/${name}`)));
let notices='mdview includes the following open-source software.\n\n';
for(const name of await readdir('node_modules')){if(name.startsWith('.')||name.startsWith('@'))continue;try{const pkg=JSON.parse(await readFile(`node_modules/${name}/package.json`,'utf8'));const files=await readdir(`node_modules/${name}`);const license=files.find(f=>/^licen[sc]e(?:\.txt|\.md)?$/i.test(f));if(license)notices+=`\n--- ${name} ${pkg.version} ---\n${await readFile(`node_modules/${name}/${license}`,'utf8')}\n`;}catch{}}
await writeFile('dist/THIRD-PARTY-NOTICES.txt',notices);

// SPDX-License-Identifier: AGPL-3.0-or-later
// Copyright © 2026 Lava Goat Software
import test from 'node:test';
import assert from 'node:assert/strict';
import {EditorState} from 'prosemirror-state';
import {parseMarkdown,serializeMarkdown,schema,serializer,headingSlug} from '../src/markdown.js';
const cases=[
'# Hello\n\nA **bold** and *italic* sentence.\n',
'---\ntitle: Hello\ntags: [one, two]\n---\n\n# Start\n',
'> Quote\n>\n> A paragraph\n\n- first\n  - nested\n- last\n',
'- [ ] One\n- [x] Two\n\n1. Ordered\n2. Next\n',
'| Left | Center | Right |\n| :--- | :---: | ---: |\n| x | **Y** | a\\|b |\n',
'Paragraph [link][id].\n\n[id]: https://example.com "Title"\n',
'<div onclick="alert(1)">Hello</div>\n\nText <em>raw</em>.\n',
'# CRLF 🪷\r\n\r\nRésumé **café**.\r\n',
'```swift\nlet a = "````"\n```\n',
'Line one  \nLine two\n\n![Alt](relative/image.png "Title")\n',
'Footnote[^ref].\n\n[^ref]: Some definition\n'
];
for(const [i,source] of cases.entries())test(`exact no-edit round-trip ${i+1}`,()=>{const result=parseMarkdown(source);assert.equal(serializeMarkdown(result.doc,result),source);result.doc.check();});
test('unrelated editing preserves raw blocks and reference definitions',()=>{const source='---\ntitle: Hello\n---\n\n# Original\n\nKeep [link][id] and ~~strike~~.\n\n[id]: https://example.com\n\n<!-- secret -->\n';const parsed=parseMarkdown(source);let state=EditorState.create({doc:parsed.doc});let pos=0;state.doc.descendants((n,p)=>{if(n.type===schema.nodes.heading)pos=p+1;});state=state.apply(state.tr.insertText('Edited ',pos));const out=serializeMarkdown(state.doc,parsed);assert.match(out,/title: Hello/);assert.match(out,/Keep \[link\]\[id\] and ~~strike~~\./);assert.match(out,/\[id\]: https:\/\/example.com/);assert.match(out,/<!-- secret -->/);assert.match(out,/# Edited Original/);});
test('task syntax maps to checked attributes and serializer preserves tasks',()=>{const parsed=parseMarkdown('- [ ] Open\n- [X] Complete\n');assert.equal(parsed.doc.child(0).child(0).attrs.checked,false);assert.equal(parsed.doc.child(0).child(1).attrs.checked,true);assert.equal(parsed.doc.child(0).textContent,'OpenComplete');const out=serializer.serialize(parsed.doc);assert.match(out,/- \[ \] Open/);assert.match(out,/- \[x\] Complete/);});
test('tables preserve alignment, escaped pipe and inline marks',()=>{const parsed=parseMarkdown(cases[4]);const table=parsed.doc.firstChild;assert.equal(table.type.name,'table');assert.equal(table.firstChild.child(0).attrs.align,'left');assert.equal(table.firstChild.child(1).attrs.align,'center');assert.equal(table.firstChild.child(2).attrs.align,'right');const out=serializer.serialize(parsed.doc);const again=parseMarkdown(out).doc;assert.ok(table.eq(again.firstChild));});
test('code fences exceed all contained backtick runs',()=>{const node=schema.nodes.code_block.create({params:'text'},schema.text('three ``` five ````` four ````'));const out=serializer.serialize(schema.nodes.doc.create(null,node));assert.ok(out.startsWith('``````text'));assert.equal(parseMarkdown(out).doc.firstChild.textContent,node.textContent);});
test('HTML is stored in inert nodes',()=>{const parsed=parseMarkdown('<script>alert(1)</script>\n\nHello <img src=x onerror=alert(1)> world.');assert.equal(parsed.doc.firstChild.type.name,'raw_block');assert.equal(parsed.doc.lastChild.child(1).type.name,'raw_inline');});
test('empty source yields editable paragraph',()=>{const parsed=parseMarkdown('');assert.equal(parsed.doc.firstChild.type.name,'paragraph');assert.equal(serializeMarkdown(parsed.doc,parsed),'');});

test('definition-only source survives adding prose',()=>{const parsed=parseMarkdown('[reference]: https://example.com\n');let state=EditorState.create({doc:parsed.doc});state=state.apply(state.tr.insertText('New prose',state.doc.content.size-1));const out=serializeMarkdown(state.doc,parsed);assert.match(out,/\[reference\]: https:\/\/example.com/);assert.match(out,/New prose/);});
test('heading anchors follow GitHub slug rules',()=>{
  assert.equal(headingSlug('Hello, World!'),'hello-world');
  assert.equal(headingSlug('  Spaces  everywhere '),'spaces--everywhere');
  assert.equal(headingSlug('snake_case & Hyphen-ated'),'snake_case--hyphen-ated');
  assert.equal(headingSlug('Café 日本語 👩🏽‍💻'),'café-日本語');
  assert.equal(headingSlug('!!!'),'section');
});

test('nested multiline blocks keep their container when reserialized',()=>{
  const examples=[
    '> ```swift\n> let x = 1\n> ```\n',
    '- Example\n\n  ```\n  one\n  two\n  ```\n',
    '> <div>\n> preserved HTML\n> </div>\n',
    '> |foo|bar|\n> |---|---|\n> |a<br>b|b|\n',
    '~~~lang`name\na ~~~ b\n~~~\n',
    '***\n\nStill a paragraph\n\n***\n'
  ];
  for(const source of examples){
    const {doc}=parseMarkdown(source);
    const result=parseMarkdown(serializer.serialize(doc));
    result.doc.check();
    assert.ok(result.doc.eq(doc),source);
  }
});

test('edited tables retain hard breaks and escaped pipes in inline code',()=>{
  const {doc}=parseMarkdown('| A | B |\n| --- | --- |\n| a<br>b | `x\\\\|y` |\n');
  const out=serializer.serialize(doc);
  assert.match(out,/a<br>b/);
  assert.ok(parseMarkdown(out).doc.eq(doc));
});

test('code with many isolated backticks can be saved',()=>{
  const code='`x'.repeat(150000);
  const node=schema.nodes.code_block.create(null,schema.text(code));
  const out=serializer.serialize(schema.nodes.doc.create(null,node));
  assert.equal(parseMarkdown(out).doc.firstChild.textContent,code);
});

test('editing beside an image preserves all words of formatted alternative text',()=>{
  const parsed=parseMarkdown('![The **blue** `bird` flies](a.png) here.');
  const state=EditorState.create({doc:parsed.doc});
  const edited=state.tr.insertText('See ',1).doc;
  const out=serializeMarkdown(edited,parsed);
  assert.match(out,/!\[The blue bird flies\]\(a\.png\)/);
  assert.ok(parseMarkdown(out).doc.eq(edited));
});

test('editing preserves CR, CRLF and LF and reuses original spellings across source changes',()=>{
  for(const eol of ['\r','\r\n','\n']){
    const parsed=parseMarkdown(['# Title','','_italic_ &amp; **bold**',''].join(eol));
    const reloaded=parseMarkdown('Changed in source'+eol,parsed.originals);
    const state=EditorState.create({doc:parsed.doc});
    const edited=state.tr.insertText('My ',1).doc;
    const expected=['# My Title','','_italic_ &amp; **bold**',''].join(eol);
    assert.equal(serializeMarkdown(edited,reloaded),expected);
    assert.equal(serializeMarkdown(edited,reloaded),expected);
  }
});

test('source ranges remain correct around a large table and a list',()=>{
  const table='| A | B |\n| --- | --- |\n'+'| _keep_ | b |\n'.repeat(500);
  const source='# A\n\n'+table+'\n* item\n  * nested\n';
  const parsed=parseMarkdown(source);
  parsed.doc.check();
  assert.equal(parsed.doc.child(1).childCount,501);
  const state=EditorState.create({doc:parsed.doc});
  assert.equal(serializeMarkdown(state.tr.insertText('Title ',1).doc,parsed),source.replace('# A','# Title A'));
});

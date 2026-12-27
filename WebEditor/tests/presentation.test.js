// SPDX-License-Identifier: AGPL-3.0-or-later
// Copyright © 2026 Lava Goat Software
import test from 'node:test';
import assert from 'node:assert/strict';
import {EditorState} from 'prosemirror-state';
import {parseMarkdown} from '../src/markdown.js';
import {presentation} from '../src/presentation.js';

test('find preserves UTF-16 offsets and treats punctuation literally across marks',()=>{
  const {doc}=parseMarkdown('İ 🪷 See **A+B**.\n\nİİ More a+b.');
  const {matches}=presentation(doc,'a+b.');
  assert.deepEqual(matches.map(({from,to})=>doc.textBetween(from,to)),['A+B.','a+b.']);
  assert.deepEqual(presentation(doc,'').matches,[]);
});

test('duplicate and colliding headings have unique anchors',()=>{
  const {doc}=parseMarkdown('# Constructor\n# Constructor\n# Dog\n# Dog-1\n# Dog\n# Dog\n# Dog-1');
  assert.deepEqual(presentation(doc,'').headings.map(h=>h.id),['constructor','constructor-1','dog','dog-1','dog-2','dog-3','dog-1-1']);
});

test('cached counts match full-text counts before, during, and after an edit',()=>{
  const {doc}=parseMarkdown('# Café\n\n<!-- raw -->\n\n🪷 It’s a **test**.\n\n- One\n- Two\n\n| A | B |\n| --- | --- |\n| | |\n');
  const state=EditorState.create({doc});
  const edited=state.tr.insertText('Hello ',1).doc;
  for(const current of [doc,edited,doc]){
    const {counts,empty}=presentation(current,'');
    const text=current.textBetween(0,current.content.size,' ');
    assert.deepEqual(counts,{words:current===edited?9:8,characters:Array.from(text).length});
    assert.equal(empty.length,2);
  }
});

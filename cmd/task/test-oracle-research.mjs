// Exercises the patched Oracle module, not a second selection implementation.
import assert from 'node:assert/strict';
import { pathToFileURL } from 'node:url';
import path from 'node:path';
import vm from 'node:vm';

const moduleURL = pathToFileURL(path.join(process.argv[2], 'dist/src/browser/actions/deepResearch.js'));
const { buildDeepResearchSelectedExpression, requireDeepResearchSelected } = await import(moduleURL);
class Element {
  constructor({ hidden = false, menu = false, text = '' } = {}) {
    Object.assign(this, { hidden, menu, textContent: text });
  }
  getBoundingClientRect() { return { width: this.hidden ? 0 : 100, height: 30 }; }
  closest() { return this.menu ? this : null; }
  getAttribute() { return ''; }
  querySelector() { return null; }
}
const root = new Element();
root.getAttribute = name => name === 'data-testid' ? 'composer' : '';
root.tagName = 'DIV';
const editor = new Element();
editor.parentElement = root;
let mentions = [];
let pills = [];
root.querySelectorAll = selector => selector.includes('app-mention-name') ? mentions : pills;
const document = { querySelectorAll: () => [editor], body: {}, documentElement: {} };
const context = { document, HTMLElement: Element, Element, window: { getComputedStyle: () => ({ display: 'block', visibility: 'visible' }) } };
const selected = () => vm.runInNewContext(buildDeepResearchSelectedExpression(), context);
assert.equal(selected(), false, 'empty composer must not select research');
pills = [new Element({ menu: true, text: 'Deep research Get a detailed report' })];
assert.equal(selected(), false, 'inactive menu item must not select research');
mentions = [new Element({ hidden: true })];
assert.equal(selected(), false, 'hidden mention must not select research');
mentions = [new Element()];
assert.equal(selected(), true, 'visible selected research mention must be accepted');
await requireDeepResearchSelected({ evaluate: async () => ({ result: { value: selected() } }) });
mentions = [];
await assert.rejects(
  requireDeepResearchSelected({ evaluate: async () => ({ result: { value: selected() } }) }),
  /prompt was not sent/,
  'selection lost after staging must block send',
);
await assert.rejects(requireDeepResearchSelected({ evaluate: async () => ({ exceptionDetails: {} }) }), /prompt was not sent/);
console.log('Oracle selected-composer positives, inactive/hidden negatives and pre-send failure passed.');

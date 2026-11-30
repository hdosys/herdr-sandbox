// Exercises the patched Oracle module, not a second selection implementation.
import assert from 'node:assert/strict';
import { pathToFileURL } from 'node:url';
import path from 'node:path';
import vm from 'node:vm';

const moduleURL = pathToFileURL(path.join(process.argv[2], 'dist/src/browser/actions/deepResearch.js'));
const { buildDeepResearchSelectedExpression, requireDeepResearchSelected, withDeepResearchDispatch, buildActivateDeepResearchExpressionForTest } = await import(moduleURL);
const { INPUT_SELECTORS, DEEP_RESEARCH_PLUS_BUTTON } = await import(pathToFileURL(path.join(process.argv[2], 'dist/src/browser/constants.js')));
const { waitForAttachmentCompletion } = await import(pathToFileURL(path.join(process.argv[2], 'dist/src/browser/actions/attachments.js')));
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
const listeners = new Map();
const window = {
  getComputedStyle: () => ({ display: 'block', visibility: 'visible' }),
  addEventListener: (name, listener) => listeners.set(name, listener),
  removeEventListener: name => listeners.delete(name),
};
const context = { document, HTMLElement: Element, Element, window };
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
const runtime = { evaluate: async ({ expression }) => ({ result: { value: vm.runInNewContext(expression, context) } }) };
for (const type of ['mousedown', 'click', 'keydown']) {
  mentions = [new Element()];
  let prevented = false;
  await assert.rejects(withDeepResearchDispatch(runtime, async () => {
    mentions = []; // Lose selection after the CDP probe but before input delivery.
    listeners.get(type)({ type, key: 'Enter', preventDefault() { prevented = true; }, stopImmediatePropagation() {} });
  }), /submission was blocked/);
  assert.equal(prevented, true, `${type} must be prevented at delivery`);
  assert.equal(listeners.size, 0, 'guard must be removed after failure');
}
mentions = [new Element()];
await withDeepResearchDispatch(runtime, async () => {
  listeners.get('click')({ type: 'click', preventDefault() { assert.fail('valid research blocked'); }, stopImmediatePropagation() {} });
});
assert.equal(listeners.size, 0);
mentions = [new Element()];
await withDeepResearchDispatch(runtime, async () => {
  const event = { type: 'keydown', key: 'Enter', preventDefault() { assert.fail('successful send blocked'); }, stopImmediatePropagation() {} };
  listeners.get('keydown')(event);
  mentions = []; // Successful submission clears the composer synchronously.
  listeners.get('keyup')({ ...event, type: 'keyup' });
  listeners.get('click')({ ...event, type: 'click' });
});
assert.equal(listeners.size, 0);
// Uploading may leave the tools menu open. Activation must select research,
// not toggle that already-open menu closed and rely on a subsequent retry.
for (const initiallyOpen of [true, false]) {
  mentions = [];
  pills = [];
  let menuOpen = initiallyOpen;
  const menu = new Element();
  const option = new Element({ text: 'Deep research Get a detailed report' });
  option.closest = selector => selector.includes('.popover') ? menu : option;
  option.dispatchEvent = event => {
    if (event.type === 'click') { menuOpen = false; mentions = [new Element()]; }
  };
  const plus = new Element();
  plus.dispatchEvent = event => { if (event.type === 'click') menuOpen = !menuOpen; };
  document.querySelector = selector => selector === DEEP_RESEARCH_PLUS_BUTTON ? plus : null;
  document.querySelectorAll = selector => {
    if (INPUT_SELECTORS.includes(selector) || selector === 'input, textarea, [contenteditable="true"]') return [editor];
    return menuOpen ? [option] : [];
  };
  const result = await vm.runInNewContext(buildActivateDeepResearchExpressionForTest(), {
    ...context, EventTarget: Element, MouseEvent: class { constructor(type) { this.type = type; } },
    setTimeout: callback => queueMicrotask(callback),
  });
  assert.equal(result.status, 'activated', `research must activate with menu initially ${initiallyOpen ? 'open' : 'closed'}`);
  assert.equal(selected(), true);
}
await assert.rejects(waitForAttachmentCompletion({ evaluate: async () => ({ result: { value: {
  state: 'disabled', uploading: true, filesAttached: true,
  attachedNames: ['private-name.md'], inputNames: [], confirmedNames: [], fileCount: 1,
} } }) }, 10, ['private-name.md'], () => {}), error => {
  assert.equal(error.details.code, 'attachment-readiness-timeout');
  assert.equal(error.details.expectedCount, 1);
  assert.deepEqual(error.details.lastObservedState, {
    sendButton: 'disabled', uploading: true, filesAttached: true,
    attachedNameCount: 1, inputFileCount: 0, confirmedExpectedCount: 0, uiFileCount: 1,
  });
  assert.equal(JSON.stringify(error.details).includes('private-name'), false);
  return true;
});
console.log('Oracle selection, dispatch, open/closed tools menu and bounded upload-failure evidence checks passed.');

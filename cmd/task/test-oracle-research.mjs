// Exercises the patched Oracle module, not a second selection implementation.
import assert from 'node:assert/strict';
import { pathToFileURL } from 'node:url';
import path from 'node:path';
import vm from 'node:vm';

const moduleURL = pathToFileURL(path.join(process.argv[2], 'dist/src/browser/actions/deepResearch.js'));
const { buildDeepResearchSelectedExpression, requireDeepResearchSelected, withDeepResearchDispatch, buildActivateDeepResearchExpressionForTest } = await import(moduleURL);
const { INPUT_SELECTORS, DEEP_RESEARCH_PLUS_BUTTON } = await import(pathToFileURL(path.join(process.argv[2], 'dist/src/browser/constants.js')));
const { waitForAttachmentCompletion } = await import(pathToFileURL(path.join(process.argv[2], 'dist/src/browser/actions/attachments.js')));
const { buildThinkingTimeExpressionForTest } = await import(pathToFileURL(path.join(process.argv[2], 'dist/src/browser/actions/thinkingTime.js')));
const { MODEL_BUTTON_SELECTOR, MENU_CONTAINER_SELECTOR, MENU_ITEM_SELECTOR } = await import(pathToFileURL(path.join(process.argv[2], 'dist/src/browser/constants.js')));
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
// The composer can be visible while its effort trigger is temporarily disabled.
// Use the original expression and its existing deadline with a controlled clock.
for (const readyAfter of [0, 250, Infinity]) {
  let clock = 0;
  let open = false;
  let disabledDispatches = 0;
  class Control extends Element {
    constructor(text, attributes = {}) { super({ text }); this.attributes = attributes; this.tagName = 'BUTTON'; }
    getAttribute(name) { return this.attributes[name] ?? null; }
    querySelectorAll() { return []; }
    matches() { return false; }
  }
  const form = new Control('');
  const trigger = new Control('6 Pro', {
    'aria-label': 'Select ChatGPT model', 'aria-haspopup': 'menu',
    'aria-controls': 'effort-menu', 'data-composer-navigation-target': 'reasoning',
  });
  trigger.disabled = readyAfter > 0;
  trigger.closest = selector => selector === 'form[data-chatgpt-composer]' ? form : null;
  trigger.dispatchEvent = event => {
    if (trigger.disabled) { disabledDispatches++; return true; }
    if (event.type === 'click') { open = true; trigger.attributes['aria-expanded'] = 'true'; }
    return true;
  };
  const option = new Control('Pro', { 'role': 'menuitemradio', 'aria-checked': 'true' });
  const menu = new Control('Medium High Pro', { 'data-testid': 'composer-intelligence-picker-content' });
  menu.querySelectorAll = selector => selector === MENU_ITEM_SELECTOR ? [option] : [];
  const doc = {
    body: form,
    querySelector: selector => selector === MODEL_BUTTON_SELECTOR ? trigger : null,
    querySelectorAll: selector => selector === MENU_CONTAINER_SELECTOR ? (open ? [menu] : []) : [],
    getElementById: name => name === 'effort-menu' && open ? menu : null,
    dispatchEvent: () => { open = false; trigger.attributes['aria-expanded'] = 'false'; return true; },
  };
  const Event = class { constructor(type, values) { this.type = type; Object.assign(this, values); } };
  const result = await vm.runInNewContext(buildThinkingTimeExpressionForTest('pro', 'GPT-6'), {
    document: doc, HTMLElement: Element, Element, EventTarget: Element, window: {},
    MouseEvent: Event, KeyboardEvent: Event, performance: { now: () => clock },
    setTimeout: (callback, duration) => {
      clock += duration;
      if (clock >= readyAfter) trigger.disabled = false;
      queueMicrotask(callback);
    },
  });
  assert.equal(disabledDispatches, 0, 'disabled trigger must never receive the opening gesture');
  if (Number.isFinite(readyAfter)) {
    assert.equal(result.status, 'already-selected', 'the first selection must wait for actual readiness');
  } else {
    assert.equal(result.status, 'menu-not-found');
    assert.equal(result.reason, 'effort-trigger-disabled');
    assert.ok(clock <= 8000, 'permanently disabled trigger retains the existing deadline');
  }
}
console.log('Oracle research selection, dispatch, tools-menu, upload evidence and effort-readiness checks passed.');

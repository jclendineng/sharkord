import { describe, expect, test } from 'bun:test';
import { htmlToDOM, type DOMNode } from 'html-react-parser';
import { getEmojiNameFromText, isElementNode } from '../helpers';

const firstChildOf = (html: string): DOMNode => {
  const [root] = htmlToDOM(html);

  if (!root || !isElementNode(root)) throw new Error('expected an element');

  return root.children[0] as DOMNode;
};

describe('getEmojiNameFromText', () => {
  test('finds the name of a custom emoji sent without its picture', () => {
    const node = firstChildOf(
      '<span data-type="emoji" data-name="party">:party:</span>'
    );

    expect(getEmojiNameFromText(node)).toBe('party');
  });

  test('leaves a standard emoji to its own character', () => {
    const node = firstChildOf(
      '<span data-type="emoji" data-name="smile">😄</span>'
    );

    expect(getEmojiNameFromText(node)).toBeUndefined();
  });

  test('leaves the same text outside an emoji alone', () => {
    expect(
      getEmojiNameFromText(firstChildOf('<p>:party:</p>'))
    ).toBeUndefined();
  });
});

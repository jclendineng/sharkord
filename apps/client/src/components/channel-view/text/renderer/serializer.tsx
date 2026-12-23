import { ChannelChip } from '@/components/channel-chip';
import { RoleMentionChip } from '@/components/role-mention-chip';
import { getUrlFromServer } from '@/helpers/get-file-url';
import { MessageNodeType, parseDomCommand } from '@sharkord/shared';
import { type DOMNode } from 'html-react-parser';
import { CommandOverride } from '../overrides/command';
import {
  CustomEmojiOverride,
  NamedCustomEmoji
} from '../overrides/custom-emoji';
import { MentionOverride } from '../overrides/mention';
import { getEmojiNameFromText, isElementNode } from './helpers';

const serializer = (domNode: DOMNode, messageId: number) => {
  try {
    // custom emoji are stored as /public/... paths, which only point at the server when it runs
    // at the root, so they are made absolute against wherever the client is served from
    if (
      isElementNode(domNode) &&
      domNode.name === 'img' &&
      domNode.attribs.src?.startsWith('/public/')
    ) {
      const src = `${getUrlFromServer()}${domNode.attribs.src}`;
      const parent = domNode.parent as DOMNode | null;

      if (
        parent &&
        isElementNode(parent) &&
        parent.attribs['data-type'] === MessageNodeType.EMOJI &&
        parent.attribs['data-name']
      ) {
        return (
          <CustomEmojiOverride
            name={parent.attribs['data-name']}
            src={src}
            alt={domNode.attribs.alt}
          />
        );
      }

      domNode.attribs.src = src;

      return undefined;
    }

    const namedEmoji = getEmojiNameFromText(domNode);

    if (namedEmoji) {
      return <NamedCustomEmoji name={namedEmoji} />;
    }

    if (isElementNode(domNode) && domNode.name === 'command') {
      const command = parseDomCommand(domNode);

      return <CommandOverride command={command} />;
    } else if (
      isElementNode(domNode) &&
      domNode.name === 'span' &&
      domNode.attribs['data-type'] === MessageNodeType.MENTION &&
      domNode.attribs['data-user-id']
    ) {
      const userId = parseInt(domNode.attribs['data-user-id'], 10);

      if (!Number.isNaN(userId)) {
        return <MentionOverride userId={userId} />;
      }
    } else if (
      isElementNode(domNode) &&
      domNode.name === 'span' &&
      domNode.attribs['data-type'] === MessageNodeType.ROLE_MENTION &&
      domNode.attribs['data-role-id']
    ) {
      const roleId = parseInt(domNode.attribs['data-role-id'], 10);

      if (!Number.isNaN(roleId)) {
        return <RoleMentionChip roleId={roleId} />;
      }
    } else if (
      isElementNode(domNode) &&
      domNode.name === 'span' &&
      domNode.attribs['data-type'] === MessageNodeType.CHANNEL_REFERENCE &&
      domNode.attribs['data-channel-id']
    ) {
      const channelId = parseInt(domNode.attribs['data-channel-id'], 10);

      if (!Number.isNaN(channelId)) {
        return <ChannelChip channelId={channelId} />;
      }
    }
  } catch (error) {
    console.error(`Error parsing DOM node for message ID ${messageId}:`, error);
  }

  return undefined;
};

export { serializer };

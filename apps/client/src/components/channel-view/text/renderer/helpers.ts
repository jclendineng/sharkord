import type { TJoinedMessage } from '@sharkord/shared';
import { getPlainTextFromHtml, MessageNodeType } from '@sharkord/shared';
import { htmlToDOM, type DOMNode, type Element } from 'html-react-parser';
import type {
  TFoundMedia,
  TFoundOpenGraph,
  TMessageMetadataLike
} from './types';

const normalizeComparableUrl = (href: string): string => {
  try {
    const url = new URL(href);

    url.hash = '';

    return url.toString();
  } catch {
    return href;
  }
};

const getDisplayHostname = (href: string): string => {
  try {
    return new URL(href).hostname.replace(/^www\./, '');
  } catch {
    return href;
  }
};

const getYoutubeVideoId = (url: URL) => {
  const hostname = url.hostname.replace(/^www\./, '');

  if (hostname === 'youtu.be') {
    return url.pathname.split('/').filter(Boolean)[0] ?? undefined;
  }

  if (hostname !== 'youtube.com' && !hostname.endsWith('.youtube.com')) {
    return undefined;
  }

  const [firstSegment, secondSegment] = url.pathname.split('/').filter(Boolean);

  if (url.pathname === '/watch') {
    return url.searchParams.get('v') ?? undefined;
  }

  if (firstSegment && ['shorts', 'embed', 'v', 'live'].includes(firstSegment)) {
    return secondSegment ?? undefined;
  }

  return undefined;
};

const getYoutubeInfo = (
  href: string
): {
  isYoutube: boolean;
  videoId: string | undefined;
} => {
  try {
    const url = new URL(href);
    const videoId = getYoutubeVideoId(url);

    return { isYoutube: !!videoId, videoId };
  } catch {
    // ignore
  }

  return { isYoutube: false, videoId: undefined };
};

// html-dom-parser builds its nodes from its own bundled copy of domhandler, so they are never
// instances of the Element that html-react-parser exports and `instanceof` is always false
const isElementNode = (node: DOMNode): node is Element => 'attribs' in node;

// the name of an emoji whose element holds only :name:, never one that holds its own character
const getEmojiNameFromText = (node: DOMNode): string | undefined => {
  const parent = node.parent as DOMNode | null;

  if (!parent || !isElementNode(parent) || !('data' in node)) return undefined;

  const name = parent.attribs['data-name'];

  if (
    !name ||
    parent.attribs['data-type'] !== MessageNodeType.EMOJI ||
    node.data !== `:${name}:`
  ) {
    return undefined;
  }

  return name;
};

const collectLinkHrefs = (nodes: DOMNode[]): string[] =>
  nodes.flatMap((node) => {
    if (!isElementNode(node)) return [];

    const childHrefs = collectLinkHrefs(node.children as DOMNode[]);

    if (node.name === 'a' && node.attribs.href) {
      return [node.attribs.href, ...childHrefs];
    }

    return childHrefs;
  });

const extractYoutubeVideoIds = (html: string): string[] => {
  const videoIds = new Set<string>();

  for (const href of collectLinkHrefs(htmlToDOM(html))) {
    const { videoId } = getYoutubeInfo(href);

    if (videoId) {
      videoIds.add(videoId);
    }
  }

  return [...videoIds];
};

const hasSpecializedLinkOverride = (href: string): boolean => {
  const { isYoutube } = getYoutubeInfo(href);

  return isYoutube;
};

const DIRECT_MEDIA_TYPES = new Set(['image', 'video', 'audio']);

const isMediaMetadata = (metadata: TMessageMetadataLike | null | undefined) => {
  return !!metadata?.mediaType && DIRECT_MEDIA_TYPES.has(metadata.mediaType);
};

const extractMessageOpenGraph = (
  message: TJoinedMessage,
  media: TFoundMedia[]
): TFoundOpenGraph[] => {
  const directMediaUrls = new Set(
    media.map((item) => normalizeComparableUrl(item.url))
  );
  const seenPreviewUrls = new Set<string>();

  return (message.metadata ?? [])
    .map((metadata, index) => {
      const metadataEntry = metadata as TMessageMetadataLike;

      if (
        !metadataEntry ||
        metadataEntry.kind === 'media' ||
        isMediaMetadata(metadataEntry)
      ) {
        return undefined;
      }

      if (!metadataEntry.url || hasSpecializedLinkOverride(metadataEntry.url)) {
        return undefined;
      }

      const normalizedUrl = normalizeComparableUrl(metadataEntry.url);

      if (seenPreviewUrls.has(normalizedUrl)) {
        return undefined;
      }

      seenPreviewUrls.add(normalizedUrl);

      const imageUrl = (metadataEntry.images ?? []).find((url) => {
        return !directMediaUrls.has(normalizeComparableUrl(url));
      });

      const preview: TFoundOpenGraph = {
        key: `open-graph:${normalizedUrl}:${index}`,
        url: metadataEntry.url,
        hostname: getDisplayHostname(metadataEntry.url),
        title: metadataEntry.title,
        siteName: metadataEntry.siteName,
        description: metadataEntry.description,
        imageUrl,
        faviconUrl: metadataEntry.favicons?.[0]
      };

      const hasRenderableContent =
        !!preview.title ||
        !!preview.siteName ||
        !!preview.description ||
        !!preview.imageUrl ||
        !!preview.faviconUrl;

      return hasRenderableContent ? preview : undefined;
    })
    .filter((item): item is TFoundOpenGraph => !!item);
};

// a message that is nothing but a link to the gif or image it shows, like a gif from the
// picker: the media says it all and the link above it would only repeat it
const isMediaLinkOnly = (
  content: string | null,
  media: TFoundMedia[]
): boolean => {
  if (media.length !== 1) return false;

  const text = getPlainTextFromHtml(content ?? '').trim();

  return (
    text.length > 0 &&
    normalizeComparableUrl(text) === normalizeComparableUrl(media[0]!.url)
  );
};

export {
  extractMessageOpenGraph,
  extractYoutubeVideoIds,
  getDisplayHostname,
  getEmojiNameFromText,
  getYoutubeInfo,
  getYoutubeVideoId,
  hasSpecializedLinkOverride,
  isElementNode,
  isMediaLinkOnly,
  normalizeComparableUrl
};

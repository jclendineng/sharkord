import { eq } from 'drizzle-orm';
import { db } from '..';
import { channels, files, messageFiles, messages, users } from '../schema';

// everything a person wrote or uploaded on this server, for their own copy. the joins stay in
// sql and the message files are grouped by message here, one query each
const getDataExport = async (userId: number) => {
  const [account, ownMessages, ownMessageFiles, ownFiles] = await Promise.all([
    db
      .select({
        id: users.id,
        identity: users.identity,
        name: users.name,
        bio: users.bio,
        customStatus: users.customStatus,
        createdAt: users.createdAt,
        lastLoginAt: users.lastLoginAt
      })
      .from(users)
      .where(eq(users.id, userId))
      .limit(1)
      .get(),
    db
      .select({
        id: messages.id,
        channelName: channels.name,
        isDirectMessage: channels.isDm,
        parentMessageId: messages.parentMessageId,
        content: messages.content,
        createdAt: messages.createdAt,
        editedAt: messages.editedAt
      })
      .from(messages)
      .innerJoin(channels, eq(channels.id, messages.channelId))
      .where(eq(messages.userId, userId))
      .orderBy(messages.createdAt),
    db
      .select({ messageId: messageFiles.messageId, name: files.originalName })
      .from(messageFiles)
      .innerJoin(messages, eq(messages.id, messageFiles.messageId))
      .innerJoin(files, eq(files.id, messageFiles.fileId))
      .where(eq(messages.userId, userId)),
    db
      .select({
        id: files.id,
        name: files.name,
        originalName: files.originalName,
        size: files.size,
        mimeType: files.mimeType,
        createdAt: files.createdAt
      })
      .from(files)
      .where(eq(files.userId, userId))
      .orderBy(files.createdAt)
  ]);

  const fileNamesByMessage = new Map<number, string[]>();

  for (const { messageId, name } of ownMessageFiles) {
    const names = fileNamesByMessage.get(messageId) ?? [];

    names.push(name);
    fileNamesByMessage.set(messageId, names);
  }

  return {
    account,
    messages: ownMessages.map((message) => ({
      ...message,
      files: fileNamesByMessage.get(message.id) ?? []
    })),
    files: ownFiles
  };
};

export { getDataExport };

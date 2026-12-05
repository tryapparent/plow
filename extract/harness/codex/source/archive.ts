import { closeSync, constants, createReadStream, fstatSync, openSync } from "node:fs";
import { createGunzip, createZstdDecompress } from "node:zlib";

export async function archiveBytes(file: number, offset: number, limit: number, zstd: boolean) {
  const input = createReadStream("", { fd: file, start: 0 });
  const closed = new Promise<void>(resolve => input.once("close", resolve));
  const decoder = zstd ? createZstdDecompress() : createGunzip();
  const forward = (error: Error) => decoder.destroy(error);
  input.on("error", forward);
  input.pipe(decoder);
  const chunks: Buffer[] = [];
  let position = 0;
  try {
    for await (const block of decoder) {
      const end = position + block.length;
      if (offset < end) chunks.push(block.subarray(Math.max(0, offset - position), Math.min(block.length, offset + limit - position)));
      position = end;
      if (position >= offset + limit) return { data: Buffer.concat(chunks), eof: false };
    }
    return { data: Buffer.concat(chunks), eof: true };
  } finally {
    input.destroy();
    decoder.destroy();
    await closed;
  }
}

export async function extendArchive(path: string, prior: ReturnType<typeof fstatSync>, offset: number, zstd: boolean) {
  const file = openSync(path, constants.O_RDONLY | constants.O_NOFOLLOW | constants.O_NONBLOCK);
  try {
    const st = fstatSync(file);
    if (!st.isFile() || st.dev !== prior.dev || st.ino !== prior.ino ||
        st.size !== prior.size || st.mtimeMs !== prior.mtimeMs) throw Error("source_unavailable");
  } catch (error) {
    closeSync(file);
    throw error;
  }
  return archiveBytes(file, offset, (64 << 20) + 1, zstd);
}

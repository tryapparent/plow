static Term plow_read_stdin(Env env, Term* args, IoWork* work) {
  char* data = NULL;
  size_t length = 0;
  size_t capacity = 0;
  char block[65536];
  for (;;) {
    ssize_t count = read(STDIN_FILENO, block, sizeof(block));
    if (count == 0) break;
    if (count < 0 && errno == EINTR) continue;
    if (count < 0 || length + (size_t)count > 192 * 1024 * 1024) {
      int code = count < 0 ? errno : EFBIG;
      free(data);
      return io_fail(env, code, NULL);
    }
    if (length + (size_t)count > capacity) {
      capacity = capacity ? capacity * 2 : sizeof(block);
      char* resized = realloc(data, capacity);
      if (resized == NULL) {
        free(data);
        return io_fail(env, ENOMEM, NULL);
      }
      data = resized;
    }
    memcpy(data + length, block, (size_t)count);
    length += (size_t)count;
  }
  Term value = io_str(env, data ? data : "", length);
  free(data);
  return io_done(env, value);
}

static void __attribute__((constructor)) plow_stdin_register(void) {
  io_eff(CID(read_stdin), plow_read_stdin);
}

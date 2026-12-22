#include "kesong_qjs.h"
#include "quickjs.h"

#include <stdio.h>
#include <stdlib.h>
#include <string.h>

typedef struct KReq {
  int id;
  char *name;
  char *args;
  struct KReq *next;
} KReq;

struct KeSongQjs {
  JSRuntime *js_rt;
  JSContext *ctx;
  volatile int interrupted; // 允许其它线程（超时/停用）置位，下次中断检查点生效
  KReq *head;
  KReq *tail;
};

typedef struct KBuf {
  char *data;
  size_t len;
  size_t cap;
} KBuf;

static void buf_init(KBuf *b) {
  b->cap = 256;
  b->len = 0;
  b->data = (char *)malloc(b->cap);
  b->data[0] = 0;
}

static void buf_reserve(KBuf *b, size_t extra) {
  if (b->len + extra + 1 > b->cap) {
    while (b->len + extra + 1 > b->cap) b->cap *= 2;
    b->data = (char *)realloc(b->data, b->cap);
  }
}

static void buf_appendn(KBuf *b, const char *s, size_t n) {
  buf_reserve(b, n);
  memcpy(b->data + b->len, s, n);
  b->len += n;
  b->data[b->len] = 0;
}

static void buf_append(KBuf *b, const char *s) { buf_appendn(b, s, strlen(s)); }

static void buf_escape_json(KBuf *b, const char *s) {
  buf_append(b, "\"");
  for (const unsigned char *p = (const unsigned char *)s; *p; p++) {
    unsigned char c = *p;
    switch (c) {
      case '"': buf_append(b, "\\\""); break;
      case '\\': buf_append(b, "\\\\"); break;
      case '\n': buf_append(b, "\\n"); break;
      case '\r': buf_append(b, "\\r"); break;
      case '\t': buf_append(b, "\\t"); break;
      case '\b': buf_append(b, "\\b"); break;
      case '\f': buf_append(b, "\\f"); break;
      default:
        if (c < 0x20) {
          char tmp[8];
          snprintf(tmp, sizeof(tmp), "\\u%04x", c);
          buf_append(b, tmp);
        } else {
          buf_appendn(b, (const char *)p, 1);
        }
    }
  }
  buf_append(b, "\"");
}

static char *buf_take(KBuf *b) {
  char *out = b->data;
  b->data = NULL;
  b->len = b->cap = 0;
  return out;
}

static void buf_free(KBuf *b) {
  free(b->data);
  b->data = NULL;
  b->len = b->cap = 0;
}

// 读取 JS 值的字符串表示并复制一份（返回的指针需 free）；失败返回 NULL。
static char *js_value_to_cstr(JSContext *ctx, JSValueConst value) {
  size_t len = 0;
  const char *s = JS_ToCStringLen(ctx, &len, value);
  if (!s) return NULL;
  char *copy = (char *)malloc(len + 1);
  memcpy(copy, s, len);
  copy[len] = 0;
  JS_FreeCString(ctx, s);
  return copy;
}

static void append_exception(KBuf *b, JSContext *ctx) {
  JSValue ex = JS_GetException(ctx);
  char *name = NULL;
  char *message = NULL;
  char *stack = NULL;
  if (JS_IsObject(ex)) {
    JSValue nv = JS_GetPropertyStr(ctx, ex, "name");
    JSValue mv = JS_GetPropertyStr(ctx, ex, "message");
    JSValue sv = JS_GetPropertyStr(ctx, ex, "stack");
    if (!JS_IsUndefined(nv)) name = js_value_to_cstr(ctx, nv);
    if (!JS_IsUndefined(mv)) message = js_value_to_cstr(ctx, mv);
    if (!JS_IsUndefined(sv)) stack = js_value_to_cstr(ctx, sv);
    JS_FreeValue(ctx, nv);
    JS_FreeValue(ctx, mv);
    JS_FreeValue(ctx, sv);
    if (!message) message = js_value_to_cstr(ctx, ex);
  } else {
    message = js_value_to_cstr(ctx, ex);
  }
  JS_FreeValue(ctx, ex);
  if (!message) message = strdup("脚本执行出错");
  if (!name) name = strdup("Error");
  if (!stack) stack = strdup("");
  buf_append(b, "{\"name\":");
  buf_escape_json(b, name);
  buf_append(b, ",\"message\":");
  buf_escape_json(b, message);
  buf_append(b, ",\"stack\":");
  buf_escape_json(b, stack);
  buf_append(b, "}");
  free(name);
  free(message);
  free(stack);
}

static JSValue js_native_send(JSContext *ctx, JSValueConst this_val, int argc,
                              JSValueConst *argv) {
  (void)this_val;
  KeSongQjs *rt = (KeSongQjs *)JS_GetContextOpaque(ctx);
  if (!rt || argc < 3) return JS_UNDEFINED;
  int32_t id = 0;
  if (JS_ToInt32(ctx, &id, argv[0]) < 0) return JS_UNDEFINED;
  char *name = js_value_to_cstr(ctx, argv[1]);
  char *args = js_value_to_cstr(ctx, argv[2]);
  if (name && args) {
    KReq *req = (KReq *)calloc(1, sizeof(KReq));
    req->id = id;
    req->name = name;
    req->args = args;
    req->next = NULL;
    if (rt->tail)
      rt->tail->next = req;
    else
      rt->head = req;
    rt->tail = req;
  } else {
    free(name);
    free(args);
  }
  return JS_UNDEFINED;
}

static int js_interrupt_handler(JSContext *ctx, void *opaque) {
  (void)ctx;
  KeSongQjs *rt = (KeSongQjs *)opaque;
  return rt && rt->interrupted;
}

KeSongQjs *kesong_qjs_create(size_t memory_limit, size_t stack_limit) {
  KeSongQjs *rt = (KeSongQjs *)calloc(1, sizeof(KeSongQjs));
  if (!rt) return NULL;
  rt->js_rt = JS_NewRuntime();
  if (!rt->js_rt) {
    free(rt);
    return NULL;
  }
  if (memory_limit == 0) memory_limit = 64u * 1024u * 1024u;
  if (stack_limit == 0) stack_limit = 512u * 1024u;
  JS_SetMemoryLimit(rt->js_rt, memory_limit);
  JS_SetMaxStackSize(rt->js_rt, stack_limit);
  rt->ctx = JS_NewContext(rt->js_rt);
  if (!rt->ctx) {
    JS_FreeRuntime(rt->js_rt);
    free(rt);
    return NULL;
  }
  JS_SetContextOpaque(rt->ctx, rt);
  JS_SetInterruptHandler(rt->js_rt, js_interrupt_handler, rt);
  JSValue global = JS_GetGlobalObject(rt->ctx);
  JSValue send_fn = JS_NewCFunction(rt->ctx, js_native_send, "__nativeSend", 3);
  JS_SetPropertyStr(rt->ctx, global, "__nativeSend", send_fn);
  JS_FreeValue(rt->ctx, global);
  return rt;
}

void kesong_qjs_destroy(KeSongQjs *rt) {
  if (!rt) return;
  KReq *req = rt->head;
  while (req) {
    KReq *next = req->next;
    free(req->name);
    free(req->args);
    free(req);
    req = next;
  }
  if (rt->ctx) {
    // 清掉全局引用，减少泄漏告警。
    JSContext *ctx = rt->ctx;
    JSValue global = JS_GetGlobalObject(ctx);
    JS_SetPropertyStr(ctx, global, "__nativeSend", JS_UNDEFINED);
    JS_SetPropertyStr(ctx, global, "__resolveHost", JS_UNDEFINED);
    JS_FreeValue(ctx, global);
    JS_FreeContext(ctx);
  }
  if (rt->js_rt) JS_FreeRuntime(rt->js_rt);
  free(rt);
}

char *kesong_qjs_eval(KeSongQjs *rt, const char *code, const char *filename) {
  KBuf out;
  buf_init(&out);
  if (!rt || !rt->ctx || !code) {
    buf_append(&out, "{\"ok\":false,\"error\":{\"name\":\"Error\",\"message\":\"runtime 未初始化\",\"stack\":\"\"}}");
    return buf_take(&out);
  }
  rt->interrupted = 0;
  JS_UpdateStackTop(rt->js_rt);
  JSContext *ctx = rt->ctx;
  JSValue v = JS_Eval(ctx, code, strlen(code), filename ? filename : "<eval>",
                      JS_EVAL_TYPE_GLOBAL);
  if (JS_IsException(v)) {
    buf_append(&out, "{\"ok\":false,\"error\":");
    append_exception(&out, ctx);
    buf_append(&out, "}");
    return buf_take(&out);
  }
  buf_append(&out, "{\"ok\":true,\"value\":");
  if (JS_IsUndefined(v)) {
    buf_append(&out, "null");
  } else {
    JSValue json = JS_JSONStringify(ctx, v, JS_UNDEFINED, JS_UNDEFINED);
    if (JS_IsException(json)) {
      JSValue ex = JS_GetException(ctx);
      JS_FreeValue(ctx, ex);
      buf_append(&out, "null");
    } else if (JS_IsUndefined(json)) {
      buf_append(&out, "null");
      JS_FreeValue(ctx, json);
    } else {
      char *s = js_value_to_cstr(ctx, json);
      if (s) {
        buf_append(&out, s);
        free(s);
      } else {
        buf_append(&out, "null");
      }
      JS_FreeValue(ctx, json);
    }
  }
  JS_FreeValue(ctx, v);
  buf_append(&out, "}");
  return buf_take(&out);
}

char *kesong_qjs_pump(KeSongQjs *rt) {
  KBuf out;
  buf_init(&out);
  if (!rt || !rt->ctx) {
    buf_append(&out, "{\"error\":null}");
    return buf_take(&out);
  }
  rt->interrupted = 0;
  JS_UpdateStackTop(rt->js_rt);
  JSContext *failed_ctx = NULL;
  for (int i = 0; i < 100000; i++) {
    JSContext *pctx = NULL;
    int r = JS_ExecutePendingJob(rt->js_rt, &pctx);
    if (r == 0) break;
    if (r < 0) {
      failed_ctx = pctx ? pctx : rt->ctx;
      break;
    }
  }
  if (failed_ctx) {
    buf_append(&out, "{\"error\":");
    append_exception(&out, failed_ctx);
    buf_append(&out, "}");
  } else {
    buf_append(&out, "{\"error\":null}");
  }
  return buf_take(&out);
}

char *kesong_qjs_take_requests(KeSongQjs *rt) {
  KBuf out;
  buf_init(&out);
  buf_append(&out, "[");
  if (rt) {
    KReq *req = rt->head;
    int first = 1;
    while (req) {
      KReq *next = req->next;
      if (!first) buf_append(&out, ",");
      first = 0;
      char tmp[32];
      snprintf(tmp, sizeof(tmp), "{\"id\":%d,\"name\":", req->id);
      buf_append(&out, tmp);
      buf_escape_json(&out, req->name);
      buf_append(&out, ",\"args\":");
      buf_escape_json(&out, req->args);
      buf_append(&out, "}");
      free(req->name);
      free(req->args);
      free(req);
      req = next;
    }
    rt->head = rt->tail = NULL;
  }
  buf_append(&out, "]");
  return buf_take(&out);
}

void kesong_qjs_resolve(KeSongQjs *rt, int request_id, int ok, const char *payload) {
  if (!rt || !rt->ctx) return;
  JSContext *ctx = rt->ctx;
  rt->interrupted = 0;
  JS_UpdateStackTop(rt->js_rt);
  JSValue global = JS_GetGlobalObject(ctx);
  JSValue fn = JS_GetPropertyStr(ctx, global, "__resolveHost");
  if (JS_IsFunction(ctx, fn)) {
    JSValue args[3];
    args[0] = JS_NewInt32(ctx, request_id);
    args[1] = JS_NewBool(ctx, ok != 0);
    args[2] = JS_NewString(ctx, payload ? payload : "null");
    JSValue res = JS_Call(ctx, fn, global, 3, args);
    if (JS_IsException(res)) {
      JSValue ex = JS_GetException(ctx);
      JS_FreeValue(ctx, ex);
    }
    JS_FreeValue(ctx, res);
    JS_FreeValue(ctx, args[0]);
    JS_FreeValue(ctx, args[1]);
    JS_FreeValue(ctx, args[2]);
  }
  JS_FreeValue(ctx, fn);
  JS_FreeValue(ctx, global);
}

void kesong_qjs_interrupt(KeSongQjs *rt) {
  if (rt) rt->interrupted = 1;
}

void kesong_qjs_free(char *s) { free(s); }

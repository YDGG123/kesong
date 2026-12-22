// 可颂插件运行时：QuickJS 原生封装（iOS / Android / 桌面宿主共用同一份 C 接口）。
// 只做四件事：创建隔离 runtime、执行脚本、把 JS 发起的 host 调用排进队列、回传 host 结果。
#ifndef KESONG_QJS_H
#define KESONG_QJS_H

#include <stddef.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef struct KeSongQjs KeSongQjs;

// memory_limit / stack_limit 为 0 时使用默认值（64 MB / 512 KB）。
KeSongQjs *kesong_qjs_create(size_t memory_limit, size_t stack_limit);
void kesong_qjs_destroy(KeSongQjs *rt);

// 执行一段全局脚本。返回值由调用方用 kesong_qjs_free 释放：
//   {"ok":true,"value":<json>} 或 {"ok":false,"error":{"name":"..","message":"..","stack":".."}}
char *kesong_qjs_eval(KeSongQjs *rt, const char *code, const char *filename);

// 执行待处理的 Promise job，直到队列为空或达到上限。
// 返回 JSON：{"error":null} 或 {"error":{"name":"..","message":"..","stack":".."}}
char *kesong_qjs_pump(KeSongQjs *rt);

// 取出 JS 侧排入的 host 调用请求并清空队列。返回 JSON 数组字符串：
//   [{"id":1,"name":"net.fetch","args":"<JSON 字符串>"}]
char *kesong_qjs_take_requests(KeSongQjs *rt);

// 回传 host 调用结果（payload 为 JSON 字符串；ok=0 时形如 {"code":"..","message":".."}）。
void kesong_qjs_resolve(KeSongQjs *rt, int request_id, int ok, const char *payload);

// 请求中断当前正在执行的脚本（下一次中断检查点生效）。
void kesong_qjs_interrupt(KeSongQjs *rt);

void kesong_qjs_free(char *s);

#ifdef __cplusplus
}
#endif

#endif

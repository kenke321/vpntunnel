// Node.js 代理引导脚本 (兼容 Node 22/24, undici v7/v8)
// 让 Claude Code 的 fetch 请求通过 HTTPS_PROXY 环境变量指定的 HTTP 代理
try {
  var proxy = process.env.HTTPS_PROXY || process.env.HTTP_PROXY;
  if (!proxy) throw new Error("no proxy env");

  // 按优先级查找 undici 包
  var undici;
  var paths = [
    "/opt/homebrew/lib/node_modules/undici",           // brew (macOS ARM)
    "/usr/local/lib/node_modules/undici",              // brew (macOS Intel)
    process.env.HOME + "/.npm-global/lib/node_modules/undici",  // npm prefix
    process.env.HOME + "/node_modules/undici",
  ];
  for (var i = 0; i < paths.length; i++) {
    try { undici = require(paths[i]); break; } catch(e) {}
  }
  if (!undici) throw new Error("undici not found");

  if (typeof undici.EnvHttpProxyAgent === "function") {
    undici.setGlobalDispatcher(new undici.EnvHttpProxyAgent());
  } else if (typeof undici.ProxyAgent === "function") {
    undici.setGlobalDispatcher(new undici.ProxyAgent(proxy));
  }
} catch(e) {
  // 静默失败
}

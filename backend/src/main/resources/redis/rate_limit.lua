-- 限频计数 Lua 脚本（redis 规范 §3：限流+校验原子化用 Lua 一次完成）
-- 参数：ARGV[1]=key, ARGV[2]=limit, ARGV[3]=ttl(秒)
-- 返回：1=允许(未超限), 0=拒绝(超限)
local current = redis.call('INCR', ARGV[1])
if current == 1 then
    redis.call('EXPIRE', ARGV[1], tonumber(ARGV[3]))
end
if current > tonumber(ARGV[2]) then
    return 0
else
    return 1
end

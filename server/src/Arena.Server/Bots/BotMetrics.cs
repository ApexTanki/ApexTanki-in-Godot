using System.Diagnostics;

namespace Arena.Server.Bots;

// Measure only the synchronous policy block on one thread; async hub I/O is excluded explicitly.
public sealed class BotMetrics
{
    private long _ticks, _bytes, _count, _max;
    private double _next;
    public void Add(long start, long bytes)
    {
        var elapsed = Stopwatch.GetTimestamp() - start;
        _ticks += elapsed; _bytes += GC.GetAllocatedBytesForCurrentThread() - bytes;
        _max = Math.Max(_max, elapsed); _count++;
    }
    public object? Poll(double now, int bots)
    {
        if (now < _next || _count == 0) return null;
        _next = now + 10;
        var result = new { bots, samples = _count, meanMs = _ticks * 1000d / Stopwatch.Frequency / _count,
            maxMs = _max * 1000d / Stopwatch.Frequency, bytesPerTick = _bytes / _count };
        _ticks = _bytes = _count = _max = 0;
        return result;
    }
}

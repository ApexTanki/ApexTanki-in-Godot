using System.Diagnostics;
using System.Text.Json;
using Arena.Contracts.Realtime;
using Arena.Server.Bots;
using Xunit;

namespace Arena.Server.Tests;

[Trait("Category", "Perf")]
public sealed class BotBenchmarkTests
{
    [Fact] public void ReplayFrozenPolicyAndExpertAgainstIdenticalObservedMotion()
    {
        const int frames = 4000;
        var records = new List<object>();
        foreach (var count in new[] { 1, 6, 16 })
        {
            var views = new BotObservation[frames];
            for (var frame = 0; frame < frames; frame++)
            {
                var sample = frame / 4 * .2 + 1;
                var x = Math.Sin(sample * .3) * 15;
                var p = new Vector3Dto(x, 0, -40);
                views[frame] = new("bot", new(0,0,0), .1, 20, true, false, true, true, 1,
                    [new("target",p,BotMemory.Length(p),0,true,Math.Atan2(-x,40))],
                    [new(20,0,0),new(-20,0,0)],null,SampleTime:sample,
                    Weapon:new("twins","projectile",80,30,8,65));
            }
            foreach (var upgraded in new[] { false, true })
            {
                for (var repeat = -1; repeat < 3; repeat++)
                {
                    var old = Enumerable.Range(0,count).Select(i => new BotBaselinePolicy(i, BotSkill.Find("hard"))).ToArray();
                    var expert = Enumerable.Range(0,count).Select(i => new BotBrain(i, BotSkill.Find("hard"))).ToArray();
                    double miss = 0; int samples = 0, switches = 0, recoveryFrames = 0;
                    var previous = new string?[count];
                    var bytes = GC.GetAllocatedBytesForCurrentThread();
                    var start = Stopwatch.GetTimestamp();
                    for (var frame = 0; frame < frames; frame++)
                    {
                        var now = frame * .05 + 1;
                        for (var i = 0; i < count; i++)
                        {
                            var action = upgraded ? expert[i].Decide(views[frame],"red",null,now) : old[i].Decide(views[frame],"red",null,now);
                            if (previous[i] is not null && previous[i] != action.Intent) switches++;
                            previous[i] = action.Intent;
                            if (action.Intent == "Unstick") recoveryFrames++;
                            if (frame > 20 && action.AimYaw is { } yaw)
                            {
                                var travel = BotMemory.Length(views[frame].Visible[0].Position) / 65;
                                var expectedX = Math.Sin((now + travel) * .3) * 15;
                                miss += Math.Abs(-Math.Tan(yaw) * 40 - expectedX);
                                samples++;
                            }
                        }
                    }
                    var elapsed = Stopwatch.GetElapsedTime(start).TotalMilliseconds;
                    var allocated = GC.GetAllocatedBytesForCurrentThread() - bytes;
                    if (repeat >= 0) records.Add(new { policy = upgraded ? "expert" : "baseline", bots = count, repeat,
                        frames, msPerSquadTick = elapsed / frames, bytesPerSquadTick = (double)allocated / frames,
                        meanHorizontalInterceptErrorMetres = miss / samples, switches, recoveryFrames });
                }
            }
        }
        var directory = new DirectoryInfo(AppContext.BaseDirectory);
        while (directory is not null && !Directory.Exists(Path.Combine(directory.FullName,"client"))) directory = directory.Parent;
        Assert.NotNull(directory);
        var work = Path.Combine(directory!.FullName,".work");
        Directory.CreateDirectory(work);
        var output = Path.Combine(work,"expert-policy-benchmark.json");
        File.WriteAllText(output,JsonSerializer.Serialize(records,new JsonSerializerOptions { WriteIndented = true }));
        Assert.Equal(18,records.Count);
    }
}

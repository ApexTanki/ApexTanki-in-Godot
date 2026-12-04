namespace Arena.Server.Garage.Containers;

/// <summary>
/// The randomness of a container roll, injectable so tests can seed it. The two calls are the two the reference makes:
/// <c>random.nextDouble()</c> for the rarity and <c>random.nextInt(n)</c> for the entry within it
/// (GiftsServices.java:331, 352, 368).
/// </summary>
public interface IContainerRandom
{
    /// <summary>A double in [0, 1).</summary>
    double NextDouble();

    /// <summary>An int in [0, <paramref name="maxExclusive"/>); <paramref name="maxExclusive"/> is at least 1.</summary>
    int Next(int maxExclusive);
}

/// <summary>The production source: <see cref="Random.Shared"/>, which is safe to use from any thread.</summary>
public sealed class SharedContainerRandom : IContainerRandom
{
    public double NextDouble() => Random.Shared.NextDouble();

    public int Next(int maxExclusive) => Random.Shared.Next(maxExclusive);
}

/// <summary>A seeded, deterministic source (tests, tools). Calls are serialised because <see cref="Random"/> is not thread-safe.</summary>
public sealed class SeededContainerRandom(int seed) : IContainerRandom
{
    private readonly Random _random = new(seed);
    private readonly Lock _gate = new();

    public double NextDouble()
    {
        lock (_gate)
        {
            return _random.NextDouble();
        }
    }

    public int Next(int maxExclusive)
    {
        lock (_gate)
        {
            return _random.Next(maxExclusive);
        }
    }
}

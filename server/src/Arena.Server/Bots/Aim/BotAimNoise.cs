namespace Arena.Server.Bots;

/// <summary>
/// A bot's hand on the turret: a slow, smooth wobble of the aim that never repeats like one sine, the same for the same
/// seed, never larger than the skill's aim error (BotSkill.AimErrorRadians). ASSUMPTION (AI tuning, not game content): three
/// wobbles between 0.5 and 2.5 rad/s, weighted 1/2, 1/3, 1/6.
/// </summary>
public sealed class BotAimNoise
{
    private static readonly double[] Weights = [1.0 / 2, 1.0 / 3, 1.0 / 6];
    private readonly double[] _frequencies = new double[3];
    private readonly double[] _phases = new double[3];

    public BotAimNoise(int seed)
    {
        var random = new Random(seed);
        for (var i = 0; i < 3; i++)
        {
            _frequencies[i] = .5 + (random.NextDouble() * 2);
            _phases[i] = random.NextDouble() * 2 * Math.PI;
        }
    }

    /// <summary>The aim's offset in radians at <paramref name="time"/> seconds, within ±<paramref name="amplitude"/>.</summary>
    public double At(double time, double amplitude)
    {
        var sum = 0.0;
        for (var i = 0; i < 3; i++) sum += Weights[i] * Math.Sin((_frequencies[i] * time) + _phases[i]);
        return sum * amplitude;
    }
}

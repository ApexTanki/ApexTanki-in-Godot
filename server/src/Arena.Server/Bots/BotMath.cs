using Arena.Contracts.Realtime;

namespace Arena.Server.Bots;

/// <summary>A vector in metres (or metres per second) for the bots' hot paths: a value, never allocated.</summary>
public readonly record struct BotVec(double X, double Y, double Z)
{
    public static BotVec From(Vector3Dto? value) => value is null ? default : new(value.X, value.Y, value.Z);
    public Vector3Dto ToDto() => new(X, Y, Z);

    public static BotVec operator +(BotVec a, BotVec b) => new(a.X + b.X, a.Y + b.Y, a.Z + b.Z);
    public static BotVec operator -(BotVec a, BotVec b) => new(a.X - b.X, a.Y - b.Y, a.Z - b.Z);
    public static BotVec operator *(BotVec a, double scale) => new(a.X * scale, a.Y * scale, a.Z * scale);

    public double Dot(BotVec other) => (X * other.X) + (Y * other.Y) + (Z * other.Z);
    public double Length => Math.Sqrt(Dot(this));

    /// <summary>
    /// The game's yaw of this direction: atan2(−x, −z) — straight ahead (−Z) is 0, +X is −π/2 (bot_world.gd "gunYaw",
    /// PlayerTank's turret yaw).
    /// </summary>
    public double Yaw => Math.Atan2(-X, -Z);

    /// <summary><paramref name="angle"/> folded into (−π, π].</summary>
    public static double WrapAngle(double angle) => Math.Atan2(Math.Sin(angle), Math.Cos(angle));
}

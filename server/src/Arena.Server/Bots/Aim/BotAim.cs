namespace Arena.Server.Bots;

/// <summary>
/// One aim decision's inputs. <paramref name="Target"/> was seen <paramref name="SampleAge"/> seconds ago (the worker senses
/// every Bots:Expert:PerceptionSeconds) moving at <paramref name="TargetVelocity"/>; the command reaches the turret after
/// <paramref name="Latency"/>; the turret turns at <paramref name="TurnSpeed"/> rad/s, reached at
/// <paramref name="TurnAcceleration"/> rad/s² (the garage catalog's turret numbers); a shell flies at
/// <paramref name="ShellSpeed"/> m/s (0: the hit is instant); a charged beam fires <paramref name="ChargeLeft"/> seconds from
/// now while charging, else its whole <paramref name="ChargeTotal"/> after the trigger. No lead reaches past
/// <paramref name="Horizon"/> seconds (Bots:Expert:PredictionSeconds).
/// </summary>
public sealed record BotAimInput(BotDelivery Delivery, BotVec Muzzle, BotVec OwnVelocity, double GunYaw, BotVec Target,
    BotVec TargetVelocity, double SampleAge, double ShellSpeed, double TurnSpeed, double TurnAcceleration, bool Charging,
    double ChargeLeft, double ChargeTotal, double Latency, double Horizon);

/// <summary>
/// Where to aim: <paramref name="Point"/> and its <paramref name="Yaw"/> from the muzzle; <paramref name="DelaySeconds"/> until
/// the shot leaves (the command's way, the turret's slew, a beam's charge); <paramref name="LeadSeconds"/> how far ahead of
/// the sighting the target was carried (its age, the delay and the shell's flight).
/// </summary>
public readonly record struct BotAimSolution(BotVec Point, double Yaw, double DelaySeconds, double LeadSeconds);

/// <summary>
/// The bots' lead (bot plan phase 9, review gap G5): a shell is led from where the muzzle will be when it leaves — the bot's
/// own motion over the command's delay and the turret's slew — to where the target will be when the shell arrives (shells
/// fly straight at a fixed speed and do not take the tank's velocity, weapon_projectile.gd); a charged beam is led over the
/// charge (the turret can still turn while it charges, so the slew counts only when it is longer); a stale sighting is
/// carried forward to now. Pure.
/// </summary>
public static class BotAim
{
    private const int Iterations = 5;

    public static BotAimSolution Solve(BotAimInput input)
    {
        var horizon = Math.Max(0, input.Horizon);
        var point = input.Target + (input.TargetVelocity * Math.Min(input.SampleAge, horizon));
        double delay = 0, lead = 0;
        var muzzle = input.Muzzle;
        // The slew depends on where the aim ends and the aim on the slew: a few rounds settle it.
        for (var round = 0; round < Iterations; round++)
        {
            var turn = Math.Abs(BotVec.WrapAngle((point - input.Muzzle).Yaw - input.GunYaw));
            var slew = SlewSeconds(turn, input.TurnSpeed, input.TurnAcceleration);
            var charge = input.Delivery == BotDelivery.ChargedBeam ? (input.Charging ? input.ChargeLeft : input.ChargeTotal) : 0;
            delay = Math.Max(0, input.Latency) + Math.Max(slew, Math.Max(0, charge));
            muzzle = input.Muzzle + (input.OwnVelocity * delay);
            var flight = input.ShellSpeed > 0
                ? FlightSeconds(muzzle, input.Target + (input.TargetVelocity * (input.SampleAge + delay)), input.TargetVelocity, input.ShellSpeed)
                : 0;
            lead = Math.Min(input.SampleAge + delay + flight, horizon);
            point = input.Target + (input.TargetVelocity * lead);
        }

        return new BotAimSolution(point, (point - muzzle).Yaw, delay, lead);
    }

    /// <summary>
    /// How long a turret at rest takes to turn <paramref name="angle"/> radians: it speeds up at <paramref name="acceleration"/>
    /// to <paramref name="speed"/> and stops on the mark. ASSUMPTION: no slowing down before the mark (PlayerTank stops the
    /// turret at its aim yaw).
    /// </summary>
    public static double SlewSeconds(double angle, double speed, double acceleration)
    {
        if (angle <= 0) return 0;
        if (speed <= 0 || acceleration <= 0) return double.PositiveInfinity;
        var rampAngle = speed * speed / (2 * acceleration);
        return angle <= rampAngle ? Math.Sqrt(2 * angle / acceleration) : (speed / acceleration) + ((angle - rampAngle) / speed);
    }

    /// <summary>
    /// The flight time of a shell of <paramref name="speed"/> from <paramref name="muzzle"/> to a target now at
    /// <paramref name="target"/> moving at <paramref name="velocity"/>: the first time the two meet, or the straight distance
    /// over the speed when the target outruns the shell.
    /// </summary>
    private static double FlightSeconds(BotVec muzzle, BotVec target, BotVec velocity, double speed)
    {
        var relative = target - muzzle;
        var a = velocity.Dot(velocity) - (speed * speed);
        var b = 2 * relative.Dot(velocity);
        var c = relative.Dot(relative);
        if (Math.Abs(a) < 1e-9) return b < 0 ? -c / b : relative.Length / speed;
        var discriminant = (b * b) - (4 * a * c);
        if (discriminant < 0) return relative.Length / speed;
        var root = Math.Sqrt(discriminant);
        var first = (-b - root) / (2 * a);
        var second = (-b + root) / (2 * a);
        var meet = first > 0 && second > 0 ? Math.Min(first, second) : Math.Max(first, second);
        return meet > 0 ? meet : relative.Length / speed;
    }
}

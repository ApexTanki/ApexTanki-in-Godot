using Arena.Server.Garage;
using Arena.Server.Garage.Containers;
using Arena.Server.Persistence;
using Xunit;

namespace Arena.Server.Tests;

/// <summary>
/// The paints of the owner's paints folder (owner request of 2026-10-06, docs/GARAGE_SPEC.md §12) were 610 container-only garage
/// items generated from <c>paints_folder.json</c>. Since 2026-10-15 (owner: "keep only the official Tanki Online garage paints") the
/// file says "removed": holiday, a classic garage paint, moved into the garage, the catalog has none of the other 609, and
/// <see cref="GarageCatalog.RemovedFolderPaintIds"/> names them for the startup migration, which takes them out of every garage for
/// no refund. Plus the frozen list of the old TLVK paints that left the game with their refund.
/// </summary>
public sealed class FolderPaintTests
{
    private readonly GarageCatalog _catalog = new();

    [Fact]
    public void TheFolder_KeepsTheOwnersContainerPaints_ItsOther328IdsAreNeitherACatalogItemNorAGaragePaint()
    {
        // 2026-10-25: the 285 folder paints of the owner's container list are back (the 613 rows: the 609 of 2026-10-15 and four
        // the list added, Maroon, Mustard, Carbon under carbon_classic and Stained glass); the other 328 stay removed.
        Assert.Equal(285, GarageCatalog.FolderPaintRows.Length);

        var removed = GarageCatalog.RemovedFolderPaintIds;
        Assert.Equal(328, removed.Length);
        Assert.Equal(removed.Length, removed.Distinct(StringComparer.Ordinal).Count());
        var garagePaintIds = _catalog.ByCategory(GarageCategories.Paint).Select(item => item.Id).ToHashSet(StringComparer.Ordinal);
        Assert.Equal(55 + 285, garagePaintIds.Count); // green, holiday, sandstone, emerald, inferno, claude, the six LineageTanks legendaries, the premium paint (2026-10-25), the 42 reference paints + the folder's
        Assert.All(removed, id => Assert.False(_catalog.TryGet(id, out _), id));
        Assert.DoesNotContain(removed, id => garagePaintIds.Contains(id));
        Assert.All(removed, id => Assert.False(GarageCatalog.IsFolderPaint(id), id));
        // Holiday, the folder's 610th paint, is a garage paint now: free, like green.
        Assert.DoesNotContain("holiday", removed);
        Assert.True(_catalog.TryGet("holiday", out var holiday) && holiday.Purchasable && holiday.ListedPrice(0) == 0);
        // The paints retired before them keep their own refund: purple, carbon and cobalt (2026-10-06), nordic (2026-10-15) and
        // the TLVK paints of 1.0.3b the folder did not keep.
        Assert.DoesNotContain(removed, id => id is "purple" or "carbon" or "cobalt" or "nordic");
        Assert.DoesNotContain(removed, id => GarageCatalog.RetiredTlvkPaintRefunds.ContainsKey(id));
    }

    [Fact]
    public void EveryRemovedFolderPaint_IsRetiredByTheStartupMigration_ForNothing()
    {
        // None was ever sold for crystals, and /unlockgarage gave all of them to anyone who asked: a list-price refund would mint
        // crystals (SqliteDatabase.RemoveRetiredPaintsAsync deletes them, refund 0).
        Assert.All(GarageCatalog.RemovedFolderPaintIds, id =>
        {
            Assert.True(SqliteDatabase.RetiredPaintRefunds.TryGetValue(id, out var refund), id);
            Assert.Equal(0, refund);
        });
        Assert.False(SqliteDatabase.RetiredPaintRefunds.ContainsKey("holiday"));
    }

    [Fact]
    public void TheCatalog_HoldsTheGaragePaints_Claude_TheLineageLegendaries_AndTheListedFolderPaints_365Items_TheContainerOnesNotForSale()
    {
        // 12 turrets + 7 hulls + 55 + 285 paints + 6 supplies; Claude, the six LineageTanks legendaries and the folder paints are
        // container-only (2026-10-25); the premium paint is never sold either (given while the Premium Account runs, 2026-10-25).
        // + the 13 protection modules (2026-10-25) while they are switched on (off for 1.1.4b).
        Assert.Equal(12 + 7 + (GarageCatalog.ProtectionModulesEnabled ? 13 : 0) + 55 + 285 + 6, _catalog.All.Length);
        Assert.Equal(55 + 285, _catalog.All.Count(item => item.Category == GarageCategories.Paint));
        Assert.All(_catalog.All, item => Assert.Equal(item.Id != "claude" && item.Id != Arena.Server.Players.PremiumService.PaintId && !ContainerPrizes.LineageLegendaryPaints.Contains(item.Id) && !GarageCatalog.IsFolderPaint(item.Id), item.Purchasable));
    }

    [Fact]
    public void ARemovedFolderPaint_IsFoundByNeitherItsIdNorItsName()
    {
        // What /addpaint looks a paint up by: the id, else the English, else the Russian name ("Liquid Metal" was liquid_metal's).
        Assert.False(_catalog.TryFindPaint("aero", out _));
        Assert.False(_catalog.TryFindPaint("acid", out _));
        Assert.False(_catalog.TryFindPaint("450 Nanometers", out _));
        Assert.True(_catalog.TryFindPaint("jade", out var jade) && jade.Id == "jade"); // a garage paint still is
        Assert.True(_catalog.TryFindPaint("Liquid Metal", out var liquid) && liquid.Id == "liquid_metal"); // and a listed folder paint (2026-10-25)
    }

    [Fact]
    public void TheOldTlvkPaints_AreFrozenWithTheirRefund_AndTheOnesTheFolderKeptLeftWithTheFolder()
    {
        var refunds = GarageCatalog.RetiredTlvkPaintRefunds;

        Assert.NotEmpty(refunds);
        Assert.All(refunds, pair => Assert.Contains(pair.Value, new[] { 400, 1_500, 5_000, 25_000 })); // the old stage's tier prices
        Assert.All(refunds.Keys, id => Assert.False(_catalog.TryGet(id, out _), id));
        // A TLVK paint the folder had kept and the owner's list of 2026-10-25 does not name ("aero") stays removed, for nothing.
        Assert.False(refunds.ContainsKey("aero"));
        Assert.Contains("aero", GarageCatalog.RemovedFolderPaintIds);
        // The migration's table is these plus purple, carbon, cobalt and nordic, plus the removed folder paints.
        Assert.Equal(4 + refunds.Count + GarageCatalog.RemovedFolderPaintIds.Length, SqliteDatabase.RetiredPaintRefunds.Count);
    }
}

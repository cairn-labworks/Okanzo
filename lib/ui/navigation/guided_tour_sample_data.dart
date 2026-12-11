import '../../data/local/entity/asset_entity.dart';
import '../../data/local/entity/liability_entity.dart';
import '../../data/local/entity/portfolio_entity.dart';
import '../../data/local/entity/portfolio_snapshot_entity.dart';
import '../../domain/model/asset_type.dart';
import '../../domain/model/liability_type.dart';
import '../../domain/model/net_worth_summary.dart';
import '../../domain/model/net_worth_trend.dart';
import '../../domain/model/precious_metal.dart';
import '../home/category_groups.dart';
import '../home/home_view_model.dart';
import '../portfolio/portfolio_list_view_model.dart';
import '../statistics/statistics_view_model.dart';

/// Pure in-memory illustrative data displayed ONLY while the Guided Tour is
/// active so first-time users see realistic numbers, categories, donut charts,
/// and holding-entry previews without writing anything to the database.
class GuidedTourSampleData {
  const GuidedTourSampleData._();

  static const PortfolioEntity primaryPortfolio = PortfolioEntity(
    id: -1,
    name: 'Personal',
    isDefault: true,
    createdAt: 0,
    updatedAt: 0,
  );

  static const PortfolioEntity secondaryPortfolio = PortfolioEntity(
    id: -2,
    name: 'Family',
    isDefault: false,
    createdAt: 0,
    updatedAt: 0,
  );

  static const PortfolioEntity businessPortfolio = PortfolioEntity(
    id: -3,
    name: 'Business',
    isDefault: false,
    createdAt: 0,
    updatedAt: 0,
  );

  static HomeState homeState(String baseCurrency, {bool hideBalances = false}) {
    final AssetEntity apple = AssetEntity(
      id: -101,
      portfolioId: primaryPortfolio.id,
      type: AssetType.stock,
      name: 'Apple Inc.',
      currency: baseCurrency,
      symbol: 'AAPL',
      quantity: 240,
      lastPrice: 225.83,
      createdAt: 0,
      updatedAt: 0,
    );
    final AssetEntity indexEtf = AssetEntity(
      id: -102,
      portfolioId: primaryPortfolio.id,
      type: AssetType.stock,
      name: 'Global Index ETF',
      currency: baseCurrency,
      symbol: 'VWCE',
      quantity: 320,
      lastPrice: 125.0,
      createdAt: 0,
      updatedAt: 0,
    );
    final AssetEntity gold = AssetEntity(
      id: -103,
      portfolioId: primaryPortfolio.id,
      type: AssetType.metals,
      name: '24K Gold',
      currency: baseCurrency,
      metal: PreciousMetal.gold,
      purity: '24K',
      quantity: 30,
      pricePerUnit: 956.67,
      customPrice: true,
      createdAt: 0,
      updatedAt: 0,
    );
    final AssetEntity cash = AssetEntity(
      id: -104,
      portfolioId: primaryPortfolio.id,
      type: AssetType.cash,
      name: 'Emergency Reserve',
      currency: baseCurrency,
      manualValue: 40000,
      createdAt: 0,
      updatedAt: 0,
    );
    final LiabilityEntity loan = LiabilityEntity(
      id: -201,
      portfolioId: primaryPortfolio.id,
      type: LiabilityType.loan,
      name: 'Home Loan',
      currency: baseCurrency,
      amount: 14500,
      createdAt: 0,
      updatedAt: 0,
    );

    return HomeState(
      loading: false,
      portfolios: const <PortfolioEntity>[
        primaryPortfolio,
        secondaryPortfolio,
        businessPortfolio,
      ],
      activePortfolio: primaryPortfolio,
      baseCurrency: baseCurrency,
      summary: NetWorthSummary(
        baseCurrency: baseCurrency,
        totalAssets: 162900,
        totalLiabilities: 14500,
        assetBreakdown: <CategoryTotal>[
          CategoryTotal(
            typeName: AssetType.stock.storageName,
            label: AssetType.stock.displayName,
            amount: 94200,
            count: 2,
          ),
          CategoryTotal(
            typeName: AssetType.metals.storageName,
            label: AssetType.metals.displayName,
            amount: 28700,
            count: 1,
          ),
          CategoryTotal(
            typeName: AssetType.cash.storageName,
            label: AssetType.cash.displayName,
            amount: 40000,
            count: 1,
          ),
        ],
        liabilityBreakdown: <CategoryTotal>[
          CategoryTotal(
            typeName: LiabilityType.loan.storageName,
            label: LiabilityType.loan.displayName,
            amount: 14500,
            count: 1,
          ),
        ],
        hasApproximateConversions: false,
      ),
      assetGroups: <AssetCategoryGroup>[
        AssetCategoryGroup(
          type: AssetType.stock,
          total: 94200,
          baseCurrency: baseCurrency,
          items: <AssetLine>[
            AssetLine(asset: apple, convertedValue: 54200),
            AssetLine(asset: indexEtf, convertedValue: 40000),
          ],
        ),
        AssetCategoryGroup(
          type: AssetType.metals,
          total: 28700,
          baseCurrency: baseCurrency,
          items: <AssetLine>[AssetLine(asset: gold, convertedValue: 28700)],
        ),
        AssetCategoryGroup(
          type: AssetType.cash,
          total: 40000,
          baseCurrency: baseCurrency,
          items: <AssetLine>[AssetLine(asset: cash, convertedValue: 40000)],
        ),
      ],
      liabilityGroups: <LiabilityCategoryGroup>[
        LiabilityCategoryGroup(
          type: LiabilityType.loan,
          total: 14500,
          baseCurrency: baseCurrency,
          items: <LiabilityLine>[
            LiabilityLine(liability: loan, convertedValue: 14500),
          ],
        ),
      ],
      hideBalances: hideBalances,
      simpleNetWorth: false,
    );
  }

  /// Snapshot index pinned during the portfolio-growth tour demonstration.
  static const int highlightedTrendIndex = 5;

  static const List<({int daysAgo, double assets, double liabilities})>
  _trendSamples = <({int daysAgo, double assets, double liabilities})>[
    (daysAgo: 90, assets: 144000, liabilities: 16200),
    (daysAgo: 80, assets: 146200, liabilities: 16000),
    (daysAgo: 70, assets: 149500, liabilities: 15800),
    (daysAgo: 60, assets: 148100, liabilities: 15600),
    (daysAgo: 50, assets: 151800, liabilities: 15400),
    (daysAgo: 40, assets: 154600, liabilities: 15200),
    (daysAgo: 30, assets: 153200, liabilities: 15000),
    (daysAgo: 20, assets: 157400, liabilities: 14800),
    (daysAgo: 10, assets: 160300, liabilities: 14650),
    (daysAgo: 0, assets: 162900, liabilities: 14500),
  ];

  static TrendSeries trendSeries(String baseCurrency, {DateTime? now}) {
    final DateTime anchor = now ?? DateTime.now();
    final DateTime today = DateTime(anchor.year, anchor.month, anchor.day);
    final List<TrendPoint> points = List<TrendPoint>.unmodifiable(<TrendPoint>[
      for (final ({int daysAgo, double assets, double liabilities}) sample
          in _trendSamples)
        () {
          final DateTime date = PortfolioSnapshotEntity.addCalendarDays(
            today,
            -sample.daysAgo,
          );
          return TrendPoint(
            snapshotDate: PortfolioSnapshotEntity.formatLocalDay(date),
            date: date,
            totalAssets: sample.assets,
            totalLiabilities: sample.liabilities,
            netWorth: sample.assets - sample.liabilities,
            sourceCurrency: baseCurrency,
            isConverted: false,
            isConversionApproximate: false,
            updatedAt: 0,
          );
        }(),
    ]);
    return TrendSeries(
      range: TrendRange.threeMonths,
      displayCurrency: baseCurrency,
      allPoints: points,
      visiblePoints: points,
      totalSpanDays: _trendSamples.first.daysAgo,
      isShorterThanRange: false,
      hasConvertedPoints: false,
      hasApproximateConversions: false,
    );
  }

  static StatisticsState statisticsState(
    String baseCurrency, {
    DateTime? now,
  }) => StatisticsState(
    loading: false,
    portfolios: const <PortfolioEntity>[
      primaryPortfolio,
      secondaryPortfolio,
      businessPortfolio,
    ],
    activePortfolio: primaryPortfolio,
    baseCurrency: baseCurrency,
    hideBalances: false,
    totalAssets: 162900,
    totalLiabilities: 14500,
    trendSeries: trendSeries(baseCurrency, now: now),
    assetsByType: <TypeAmount>[
      TypeAmount(
        typeName: AssetType.stock.storageName,
        label: AssetType.stock.displayName,
        amount: 94200,
      ),
      TypeAmount(
        typeName: AssetType.cash.storageName,
        label: AssetType.cash.displayName,
        amount: 40000,
      ),
      TypeAmount(
        typeName: AssetType.metals.storageName,
        label: AssetType.metals.displayName,
        amount: 28700,
      ),
    ],
    liabilitiesByType: <TypeAmount>[
      TypeAmount(
        typeName: LiabilityType.loan.storageName,
        label: LiabilityType.loan.displayName,
        amount: 14500,
      ),
    ],
  );

  static List<PortfolioRow> portfolioRows(String baseCurrency) =>
      <PortfolioRow>[
        PortfolioRow(
          portfolio: primaryPortfolio,
          netWorth: 148400,
          baseCurrency: baseCurrency,
          assetCount: 4,
          liabilityCount: 1,
          totalAssets: 162900,
          totalLiabilities: 14500,
          isViewing: true,
        ),
        PortfolioRow(
          portfolio: secondaryPortfolio,
          netWorth: 56730,
          baseCurrency: baseCurrency,
          assetCount: 1,
          liabilityCount: 0,
          totalAssets: 56730,
        ),
        PortfolioRow(
          portfolio: businessPortfolio,
          netWorth: 42900,
          baseCurrency: baseCurrency,
          assetCount: 1,
          liabilityCount: 0,
          totalAssets: 42900,
        ),
      ];
}

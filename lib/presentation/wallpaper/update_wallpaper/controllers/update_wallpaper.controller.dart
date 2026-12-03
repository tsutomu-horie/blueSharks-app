import 'package:flutter/material.dart' as materialGlobal;
import 'package:get/get.dart';
import 'package:koto_blue_sharks/app/data/models/media/media.dart';
import 'package:koto_blue_sharks/app/data/models/member/member.dart';
import 'package:koto_blue_sharks/app/providers/gallery/gallery_provider.dart';
import 'package:koto_blue_sharks/app/providers/media/media_provider.dart';
import 'package:koto_blue_sharks/app/providers/member/member_provider.dart';
import 'package:koto_blue_sharks/utils/app_environment.dart';
import 'package:koto_blue_sharks/app/services/analytics_service.dart';
import 'package:koto_blue_sharks/generated/locales.g.dart';
import 'package:koto_blue_sharks/infrastructure/navigation/routes.dart';

class UpdateWallpaperController extends GetxController {
  UpdateWallpaperController({
    MemberProvider? memberProvider,
    GalleryProvider? galleryProvider,
  })  : _memberProvider = memberProvider ?? MemberProvider(),
        apiProvider = galleryProvider ?? GalleryProvider();

  final selectedPosition = LocaleKeys.all_position.tr.obs;
  final GalleryProvider apiProvider;
  final RxList<CategorizedPlayerGroup> wallpaperList = RxList([]);
  final MediaProvider mediaProvider = MediaProvider();
  final isLoading = true.obs;
  final loadFailed = false.obs;
  final profileImageLoading = false.obs;
  static const usesMemberProfiles =
      AppEnvironment.name == 'test' || AppEnvironment.usesProductionServices;
  final MemberProvider _memberProvider;

  static String _nameKey(String name) =>
      name.toLowerCase().replaceAll(RegExp(r'[\s\u3000]+'), '');

  static String _positionKey(String position) =>
      position.toLowerCase().replaceAll(RegExp(r'[\s_\-\u3000]+'), '');

  Future<String> profileWallpaper(Member wallpaper) async {
    final name = _nameKey(wallpaper.title.rendered);
    final position = _positionKey(wallpaper.categorySlug ?? '');
    if (name.isEmpty || position.isEmpty) return wallpaper.link;

    try {
      final matches = <int, Member>{};
      for (var page = 1;; page++) {
        final categories = await _memberProvider.getCategories(page: page);
        for (final category in categories) {
          if (_positionKey(category.slug) != position) continue;
          for (var memberPage = 1;; memberPage++) {
            final members = await _memberProvider.getPlayersByCategory(
                category.id, page: memberPage);
            for (final member in members) {
              final english =
                  _memberProvider.renewal.memberLabels[member.id]?.english ?? '';
              if (_nameKey(member.title.rendered) == name ||
                  _nameKey(english) == name) {
                matches[member.id] = member;
              }
            }
            if (members.length < 100) break;
          }
        }
        if (categories.length < 100) break;
      }

      if (matches.length == 1) {
        final detail =
            await _memberProvider.renewal.memberDetail(matches.values.single);
        return detail.custom_field?.main_image?.firstOrNull ?? wallpaper.link;
      }
    } catch (_) {
      // The admin image remains available if the public member site fails.
    }
    return wallpaper.link;
  }

  @override
  void onClose() {
    _memberProvider.renewal.httpClient.close();
    super.onClose();
  }
  final Map<String, materialGlobal.GlobalKey> groupKeys = <String, materialGlobal.GlobalKey>{}.obs;
  final Map<String, int> positionPriority = {
    'prop': 0,
    'hooker': 1,
    'lock': 2,
    'flanker': 3,
    'no8': 4,
    'scrumhalf': 5,
    'standoff': 6,
    'center': 7,
    'wing': 8,
    'fullback': 9,
    'utility backs': 10,
    'staff': 11,
  };
  // Store both original categories and processed player groups
  List<CategorizedPlayerGroup> _allPlayerGroups = [];

  Member? selectedWallpaper(String imageUrl, String name) {
    if (imageUrl.isEmpty) return null;

    final candidates = _allPlayerGroups
        .where((group) =>
            usesMemberProfiles ||
            group.categoryTitle != LocaleKeys.staff.tr)
        .expand((group) => group.playerGroups)
        .expand((group) => group.players);
    final urlMatches =
        candidates.where((player) => player.link == imageUrl).take(2).toList();
    if (urlMatches.isNotEmpty) return urlMatches.singleOrNull;

    final nameKey = _nameKey(name);
    if (!usesMemberProfiles || nameKey.isEmpty) return null;
    return candidates.where((player) {
      final displayName =
          '${player.playerNameKatakana ?? ''} ${player.title.rendered}';
      return _nameKey(displayName) == nameKey;
    }).take(2).singleOrNull;
  }

  final List<String> playerCategory = [
    LocaleKeys.forward_short.tr,
    LocaleKeys.back_short.tr,
    if (usesMemberProfiles) LocaleKeys.staff.tr,
  ];
  final List<String> playerCategoryFull = [
    LocaleKeys.forward.tr,
    LocaleKeys.back.tr,
    if (usesMemberProfiles) LocaleKeys.staff.tr,
  ];

  void addGroupKey(String identifier) {
    groupKeys.putIfAbsent(identifier, materialGlobal.GlobalKey.new);
  }

  void scrollToGroup(String groupIdentifier) {
    final groupKey = groupKeys[groupIdentifier];
    print("groupKey is ${groupKeys} & ${groupIdentifier}");
    if (groupKey != null && groupKey.currentContext != null) {
      materialGlobal.Scrollable.ensureVisible(
        groupKey.currentContext!,
        duration: Duration(seconds: 1),
        curve: materialGlobal.Curves.easeInOut,
      );
    }
  }

  @override
  void onInit() {
    super.onInit();
    getWallpaper();
    mediaProvider.onInit();

    AnalyticsService.logPageView(Routes.WALLPAPER_SET_PLAYER);
  }

  Future<void> getWallpaper() async {
    isLoading.value = true;
    loadFailed.value = false;
    apiProvider.onInit();

    try {
      final response = await apiProvider.fetchGalleryPlayer(() {});
      if (isClosed) return;
      _allPlayerGroups = processWallpaperCategories(response);
      wallpaperList.assignAll(filterPlayerGroups(_allPlayerGroups));
    } catch (_) {
      if (!isClosed) loadFailed.value = true;
    } finally {
      if (!isClosed) isLoading.value = false;
    }
  }

  void onSelectPosition(String selectedPos) {
    selectedPosition.value = selectedPos;
    // Filter existing processed data without fetching or reprocessing
    wallpaperList.value = filterPlayerGroups(_allPlayerGroups);
    print("filter wallpaper ${filterPlayerGroups(_allPlayerGroups)}");
  }

  List<CategorizedPlayerGroup> processWallpaperCategories(List<WallpaperCategory> categories) {
    Map<String, List<Member>> positionGroups = {};

    // Process each category
    for (var category in categories) {
      List<Member> members = category.wallpapers.map((wallpaper) {
        return Member(
          id: wallpaper.id,
          date: '',
          modified: '',
          slug: wallpaper.name.toLowerCase(),
          status: 'active',
          type: 'player',
          playerNameKatakana: wallpaper.kat_name,
          link: wallpaper.photo,
          title: Title(rendered: wallpaper.kan_name),
          categoryId: category.id,
          categorySlug: category.name.toLowerCase(),
          categoryName: category.name,
          custom_field: null,
        );
      }).toList();

      final position = category.name.toLowerCase().trim().replaceAll('-', ' ');
      positionGroups.putIfAbsent(position, () => []).addAll(members);
    }

    return _groupPositions(positionGroups);
  }

  List<CategorizedPlayerGroup> _groupPositions(
      Map<String, List<Member>> positionGroups) {
    const forwardRoles = ['prop', "hooker", "lock", "flanker", "no8"];
    const backRoles = ["scrumhalf", "standoff", "center", "wing", "fullback", "utility backs"];
    const staffRoles = ["staff"];

    // Create and sort forward groups
    List<MemberGroup> forwardGroups = [];
    for (var role in forwardRoles) {
      if (positionGroups.containsKey(role)) {
        forwardGroups.add(MemberGroup(
          title: role.toUpperCase(),
          players: positionGroups[role]!,
        ));
      }
    }

    // Create and sort back groups
    List<MemberGroup> backGroups = [];
    for (var role in backRoles) {
      if (positionGroups.containsKey(role)) {
        backGroups.add(MemberGroup(
          title: role.toUpperCase(),
          players: positionGroups[role]!,
        ));
      }
    }

    if (usesMemberProfiles) {
      for (final entry in positionGroups.entries) {
        if (!forwardRoles.contains(entry.key) &&
            !backRoles.contains(entry.key) &&
            !staffRoles.contains(entry.key)) {
          backGroups.add(MemberGroup(
            title: entry.key.toUpperCase(),
            players: entry.value,
          ));
        }
      }
    }

    // Create staff groups
    List<MemberGroup> staffGroups = [];
    for (var role in staffRoles) {
      if (positionGroups.containsKey(role)) {
        staffGroups.add(MemberGroup(
          title: role.toUpperCase(),
          players: positionGroups[role]!,
        ));
      }
    }

    // Sort groups based on position priority
    void sortMemberGroups(List<MemberGroup> groups) {
      groups.sort((a, b) {
        String slugA = a.title.toLowerCase();
        String slugB = b.title.toLowerCase();
        print("asjdka $slugA");
        return (positionPriority[slugA] ?? 999).compareTo(positionPriority[slugB] ?? 999);
      });
    }

    sortMemberGroups(forwardGroups);
    sortMemberGroups(backGroups);
    sortMemberGroups(staffGroups);

    return [
      if (forwardGroups.isNotEmpty)
        CategorizedPlayerGroup(
          categoryTitle: LocaleKeys.forward.tr,
          playerGroups: forwardGroups,
        ),
      if (backGroups.isNotEmpty)
        CategorizedPlayerGroup(
          categoryTitle: LocaleKeys.back.tr,
          playerGroups: backGroups,
        ),
      if (staffGroups.isNotEmpty)
        CategorizedPlayerGroup(
          categoryTitle: LocaleKeys.staff.tr,
          playerGroups: staffGroups,
        ),
    ];
  }

  List<CategorizedPlayerGroup> filterPlayerGroups(List<CategorizedPlayerGroup> allGroups) {
    if (selectedPosition.value == "FW") {
      return allGroups.where((group) => group.categoryTitle == LocaleKeys.forward.tr).toList();
    } else if (selectedPosition.value == "BK") {
      return allGroups.where((group) => group.categoryTitle == LocaleKeys.back.tr).toList();
    } else if (selectedPosition.value == LocaleKeys.staff.tr) {
      return allGroups.where((group) => group.categoryTitle == LocaleKeys.staff.tr).toList();
    }
    return allGroups;
  }
}

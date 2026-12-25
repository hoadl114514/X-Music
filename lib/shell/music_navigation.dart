import 'package:flutter/material.dart';

import 'destinations.dart';

class MusicNavigation extends StatelessWidget {
  const MusicNavigation({super.key, required this.selected, required this.onSelect});

  final Destination selected;
  final ValueChanged<Destination> onSelect;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    const tabs = Destination.tabs;
    final index = tabs.indexOf(selected);
    final duration = MediaQuery.disableAnimationsOf(context) ? Duration.zero : Durations.medium1;
    return Material(
      color: scheme.surface,
      child: SafeArea(
        top: false,
        child: Stack(
          children: [
            Row(
              children: [
                for (final tab in tabs)
                  Expanded(
                    child: Tooltip(
                      message: tab.shortLabel,
                      excludeFromSemantics: true,
                      child: Semantics(
                        selected: tab == selected,
                        button: true,
                        child: InkWell(
                          onTap: () => onSelect(tab),
                          child: Padding(
                            padding: const EdgeInsets.only(top: 8, bottom: 16),
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                AnimatedScale(
                                  scale: tab == selected ? 1.06 : 0.94,
                                  duration: duration,
                                  curve: Curves.easeOutCubic,
                                  child: AnimatedSwitcher(
                                    duration: duration,
                                    child: Icon(
                                      tab == selected ? tab.icon : tab.outlinedIcon,
                                      key: ValueKey(tab == selected),
                                      size: 26,
                                      color: tab == selected
                                          ? scheme.onSurface
                                          : scheme.onSurfaceVariant,
                                    ),
                                  ),
                                ),
                                const SizedBox(height: 3),
                                AnimatedDefaultTextStyle(
                                  duration: duration,
                                  style: TextStyle(
                                    fontSize: 12,
                                    fontWeight: tab == selected ? FontWeight.w800 : FontWeight.w500,
                                    color: tab == selected
                                        ? scheme.onSurface
                                        : scheme.onSurfaceVariant,
                                  ),
                                  child: Text(tab.shortLabel),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
            Positioned(
              left: 0,
              right: 0,
              bottom: 8,
              child: IgnorePointer(
                child: AnimatedAlign(
                  alignment: AlignmentDirectional(2 * index / (tabs.length - 1) - 1, 0),
                  duration: duration,
                  curve: Curves.easeInOutCubic,
                  child: FractionallySizedBox(
                    widthFactor: 1 / tabs.length,
                    child: Center(
                      heightFactor: 1,
                      child: DecoratedBox(
                        decoration: BoxDecoration(shape: BoxShape.circle, color: scheme.primary),
                        child: const SizedBox.square(dimension: 4),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

import 'package:flutter/material.dart';

import 'destinations.dart';

class MusicNavigation extends StatelessWidget {
  const MusicNavigation({super.key, required this.selected, required this.onSelect});

  final Destination selected;
  final ValueChanged<Destination> onSelect;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Material(
      color: scheme.surface,
      child: SafeArea(
        top: false,
        child: Row(
          children: [
            for (final tab in Destination.tabs)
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
                        padding: const EdgeInsets.symmetric(vertical: 8),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              tab == selected ? tab.icon : tab.outlinedIcon,
                              size: 26,
                              color: tab == selected ? scheme.onSurface : scheme.onSurfaceVariant,
                            ),
                            const SizedBox(height: 3),
                            Text(
                              tab.shortLabel,
                              style: TextStyle(
                                fontSize: 12,
                                fontWeight: tab == selected ? FontWeight.w800 : FontWeight.w500,
                                color: tab == selected ? scheme.onSurface : scheme.onSurfaceVariant,
                              ),
                            ),
                            const SizedBox(height: 4),
                            AnimatedContainer(
                              duration: Durations.short3,
                              height: 4,
                              width: 4,
                              decoration: BoxDecoration(
                                shape: BoxShape.circle,
                                color: tab == selected ? scheme.primary : Colors.transparent,
                              ),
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
      ),
    );
  }
}

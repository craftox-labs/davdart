import 'package:flutter/widgets.dart';
import 'package:forui/forui.dart';

/// The one set of icons a workspace or project can take, by the name that is
/// stored (`globe`, `rocket`, ...). The order is the picker's order. A name
/// that is not here shows the initial instead, so a newer client's icon
/// never breaks an older one.
const entityIcons = <String, IconData>{
  'globe': FLucideIcons.globe,
  'smartphone': FLucideIcons.smartphone,
  'megaphone': FLucideIcons.megaphone,
  'rocket': FLucideIcons.rocket,
  'sparkles': FLucideIcons.sparkles,
  'building': FLucideIcons.building,
  'layout-grid': FLucideIcons.layoutGrid,
  'palette': FLucideIcons.palette,
  'code': FLucideIcons.code,
  'briefcase': FLucideIcons.briefcase,
  'target': FLucideIcons.target,
  'layers': FLucideIcons.layers,
  'zap': FLucideIcons.zap,
  'heart': FLucideIcons.heart,
  'folder': FLucideIcons.folder,
  'shapes': FLucideIcons.shapes,
};

/// The icon stored as [name], or null for none or an unknown name.
IconData? entityIcon(String? name) => name == null ? null : entityIcons[name];

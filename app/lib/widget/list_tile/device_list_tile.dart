import 'package:common/model/device.dart';
import 'package:flutter/material.dart';
import 'package:localsend_app/util/device_type_ext.dart';
import 'package:localsend_app/widget/custom_progress_bar.dart';
import 'package:localsend_app/widget/device_bage.dart';
import 'package:localsend_app/widget/list_tile/custom_list_tile.dart';

class DeviceListTile extends StatelessWidget {
  final Device device;
  final bool isFavorite;

  /// If not null, this name is used instead of [Device.alias].
  /// This is the case when the device is marked as favorite.
  final String? nameOverride;

  final String? info;
  final double? progress;
  final VoidCallback? onTap;
  final VoidCallback? onFavoriteTap;

  const DeviceListTile({
    required this.device,
    this.isFavorite = false,
    this.nameOverride,
    this.info,
    this.progress,
    this.onTap,
    this.onFavoriteTap,
  });

  @override
  Widget build(BuildContext context) {
    final badgeColor = Color.lerp(Theme.of(context).colorScheme.secondaryContainer, Colors.white, 0.3)!;
    return CustomListTile(
      icon: Icon(device.deviceType.icon, size: 46),
      title: Text(nameOverride ?? device.alias, style: const TextStyle(fontSize: 20)),
      trailing: onFavoriteTap != null
          ? IconButton(
              icon: Icon(isFavorite ? Icons.favorite : Icons.favorite_border),
              onPressed: onFavoriteTap,
            )
          : null,
      subTitle: Wrap(
        runSpacing: 10,
        spacing: 10,
        children: [
          if (info != null)
            Text(info!, style: const TextStyle(color: Colors.grey))
          else if (progress != null)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 5),
              child: CustomProgressBar(progress: progress!),
            )
          else ...[
            ..._buildTransmissionBadges(device, context, badgeColor),
            if (device.deviceModel != null)
              DeviceBadge(
                backgroundColor: badgeColor,
                foregroundColor: Theme.of(context).colorScheme.onSecondaryContainer,
                label: device.deviceModel!,
              ),
          ],
        ],
      ),
      onTap: onTap,
    );
  }
}

Iterable<Widget> _buildTransmissionBadges(Device device, BuildContext context, Color badgeColor) {
  final methods = device.transmissionMethods;
  final color = Theme.of(context).colorScheme.onSecondaryContainer;
  final badges = <Widget>[];

  if (methods.contains(TransmissionMethod.http)) {
    badges.add(
      DeviceBadge(
        backgroundColor: badgeColor,
        foregroundColor: color,
        label: 'LAN • HTTP',
      ),
    );
  }

  if (methods.contains(TransmissionMethod.webrtc)) {
    badges.add(
      DeviceBadge(
        backgroundColor: badgeColor,
        foregroundColor: color,
        label: 'WebRTC',
      ),
    );
  }

  if (methods.contains(TransmissionMethod.bluetooth)) {
    badges.add(
      DeviceBadge(
        backgroundColor: badgeColor,
        foregroundColor: color,
        label: 'BT',
      ),
    );
  }

  if (badges.isEmpty && device.ip == null) {
    badges.add(
      DeviceBadge(
        backgroundColor: badgeColor,
        foregroundColor: color,
        label: 'Unknown',
      ),
    );
  }

  return badges;
}

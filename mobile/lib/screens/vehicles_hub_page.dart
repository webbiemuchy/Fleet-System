import 'package:material_ui/material_ui.dart';

import '../services/fleet_api.dart';
import 'drivers_page.dart';
import 'vehicles_page.dart';

class VehiclesHubPage extends StatelessWidget {
  const VehiclesHubPage({required this.api, super.key});
  final FleetApi api;

  @override
  Widget build(BuildContext context) => DefaultTabController(
        length: 2,
        child: Column(
          children: [
            const TabBar(tabs: [Tab(text: 'Vehicles'), Tab(text: 'Drivers')]),
            Expanded(
              child: TabBarView(children: [
                VehiclesPage(api: api),
                DriversPage(api: api),
              ]),
            ),
          ],
        ),
      );
}

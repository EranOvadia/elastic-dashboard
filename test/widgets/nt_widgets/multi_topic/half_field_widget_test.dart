import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:material_ui/material_ui.dart';

import 'package:elastic_dashboard/services/field_images.dart';
import 'package:elastic_dashboard/services/nt4_client.dart';
import 'package:elastic_dashboard/services/nt4_type.dart';
import 'package:elastic_dashboard/services/nt_connection.dart';
import 'package:elastic_dashboard/services/nt_widget_registry.dart';
import 'package:elastic_dashboard/widgets/nt_widgets/multi_topic/field_widget.dart';
import 'package:elastic_dashboard/widgets/nt_widgets/multi_topic/half_field_widget.dart';
import 'package:elastic_dashboard/widgets/nt_widgets/nt_widget.dart';

import '../../../test_util.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const String robotTopic = 'Test/Field/Robot';

  final Map<String, dynamic> halfFieldJson = {
    'topic': 'Test/Field',
    'period': 0.100,
    'field_game': 'Rebuilt',
    'coordinate_system': 'wall_blue',
    'robot_width': 0.9,
    'robot_length': 0.9,
    'show_other_objects': true,
    'show_trajectories': true,
    'field_rotation': 0.0,
    'robot_color': Colors.red.toARGB32(),
    'trajectory_color': Colors.white.toARGB32(),
    'show_robot_outside_widget': true,
    'midline_margin': 0.5,
  };

  late SharedPreferences preferences;
  late NTConnection ntConnection;
  late Map<String, dynamic> robotValues;

  setUpAll(() async {
    await FieldImages.loadFields('assets/fields/');
  });

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    preferences = await SharedPreferences.getInstance();

    // Blue Wall coordinates: x = 2 m is on the blue side of a Rebuilt field.
    robotValues = {
      robotTopic: [2.0, 4.0, 0.0],
    };

    ntConnection = createMockOnlineNT4(
      virtualTopics: [
        NT4Topic(
          name: robotTopic,
          type: NT4Type.array(NT4Type.double()),
          properties: {},
        ),
      ],
      virtualValues: robotValues,
    );
  });

  HalfFieldWidgetModel buildModel([Map<String, dynamic>? overrides]) =>
      NTWidgetRegistry.buildNTModelFromJson(
        ntConnection,
        preferences,
        HalfFieldWidget.widgetType,
        {...halfFieldJson, ...?overrides},
      ) as HalfFieldWidgetModel;

  void moveRobotTo(double x) => robotValues[robotTopic] = [x, 4.0, 0.0];

  test('Half field from json', () {
    HalfFieldWidgetModel model = buildModel();

    expect(model.type, HalfFieldWidget.widgetType);
    expect(model.field.game, 'Rebuilt');
    expect(model.coordinateSystem, CoordinateSystem.wallBlue);
    expect(model.robotWidthMeters, 0.9);
    expect(model.midlineMarginMeters, 0.5);
    expect(model.getAvailableDisplayTypes(), [
      FieldWidget.widgetType,
      HalfFieldWidget.widgetType,
    ]);
  });

  test('Half field to json', () {
    HalfFieldWidgetModel model = buildModel();

    expect(model.toJson(), halfFieldJson);
  });

  test('Midline margin defaults when missing from json', () {
    HalfFieldWidgetModel model = buildModel()..midlineMarginMeters = 1.0;
    expect(model.midlineMarginMeters, 1.0);

    Map<String, dynamic> json = Map.of(halfFieldJson)..remove('midline_margin');
    HalfFieldWidgetModel defaulted = NTWidgetRegistry.buildNTModelFromJson(
      ntConnection,
      preferences,
      HalfFieldWidget.widgetType,
      json,
    ) as HalfFieldWidgetModel;

    expect(
      defaulted.midlineMarginMeters,
      HalfFieldWidgetModel.defaultMidlineMarginMeters,
    );
  });

  test('Normal field can be shown as half field', () {
    NTWidgetModel field = NTWidgetRegistry.buildNTModelFromJson(
      ntConnection,
      preferences,
      FieldWidget.widgetType,
      halfFieldJson,
    );

    expect(
      field.getAvailableDisplayTypes(),
      contains(HalfFieldWidget.widgetType),
    );
  });

  test('Switches halves only after passing the midline margin', () {
    HalfFieldWidgetModel model = buildModel();
    final double midline = model.field.fieldWidthMeters / 2;

    expect(model.updateHalf(), FieldHalf.blue);

    // Just past the center line, but inside the 0.5 m margin: stay blue
    moveRobotTo(midline + 0.3);
    expect(model.updateHalf(), FieldHalf.blue);

    // Clearly on the red side
    moveRobotTo(midline + 1.0);
    expect(model.updateHalf(), FieldHalf.red);

    // Back over the line, inside the margin: stay red
    moveRobotTo(midline - 0.3);
    expect(model.updateHalf(), FieldHalf.red);

    // Clearly back on the blue side
    moveRobotTo(midline - 1.0);
    expect(model.updateHalf(), FieldHalf.blue);
  });

  test('Center coordinates use the sign of x', () {
    HalfFieldWidgetModel model = buildModel({'coordinate_system': 'center'});

    moveRobotTo(3.0);
    expect(model.updateHalf(), FieldHalf.blue);

    moveRobotTo(-3.0);
    expect(model.updateHalf(), FieldHalf.red);
  });

  Future<Alignment> pumpAndGetAlignment(
    WidgetTester tester,
    HalfFieldWidgetModel model,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 400,
            height: 400,
            child: ChangeNotifierProvider<NTWidgetModel>.value(
              value: model,
              child: const HalfFieldWidget(),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final OverflowBox box = tester.widget(
      find
          .descendant(
            of: find.byType(HalfFieldWidget),
            matching: find.byType(OverflowBox),
          )
          .first,
    );
    return box.alignment as Alignment;
  }

  testWidgets('Shows the half the robot is on and slides when it crosses', (
    tester,
  ) async {
    HalfFieldWidgetModel model = buildModel();
    final double midline = model.field.fieldWidthMeters / 2;

    // Blue half is on the right of the image with no rotation
    expect(await pumpAndGetAlignment(tester, model), const Alignment(1, 0));
    expect(find.byType(FieldWidget), findsOneWidget);

    final OverflowBox box = tester.widget(find.byType(OverflowBox).first);
    expect(box.maxWidth, 800);
    expect(box.maxHeight, 400);

    moveRobotTo(midline + 2.0);
    model.refresh();
    await tester.pumpAndSettle();

    final OverflowBox moved = tester.widget(find.byType(OverflowBox).first);
    expect(moved.alignment, const Alignment(-1, 0));
  });

  testWidgets('Splits vertically when the field is rotated 90 degrees', (
    tester,
  ) async {
    HalfFieldWidgetModel model = buildModel({'field_rotation': 90.0});

    expect(await pumpAndGetAlignment(tester, model), const Alignment(0, 1));

    final OverflowBox box = tester.widget(find.byType(OverflowBox).first);
    expect(box.maxWidth, 400);
    expect(box.maxHeight, 800);
  });
}

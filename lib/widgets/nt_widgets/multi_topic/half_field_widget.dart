import 'dart:math';

import 'package:dot_cast/dot_cast.dart';
import 'package:provider/provider.dart';
import 'package:vector_math/vector_math_64.dart' show radians;

import 'package:material_ui/material_ui.dart';

import 'package:elastic_dashboard/services/text_formatter_builder.dart';
import 'package:elastic_dashboard/widgets/dialog_widgets/dialog_text_input.dart';
import 'package:elastic_dashboard/widgets/nt_widgets/multi_topic/field_widget.dart';
import 'package:elastic_dashboard/widgets/nt_widgets/multi_topic/field_widget/coordinate_system_converter.dart';
import 'package:elastic_dashboard/widgets/nt_widgets/nt_widget.dart';

/// Which half of the field is being shown, in the field's internal frame
/// (origin at the field center, +X towards the blue alliance wall).
enum FieldHalf { blue, red }

/// A [FieldWidgetModel] that only shows the half of the field the robot is on.
///
/// It keeps every setting of the normal Field widget and adds a midline
/// margin: the robot has to pass the center line by this many meters before
/// the view switches sides, so it doesn't flicker when the robot sits on the line.
class HalfFieldWidgetModel extends FieldWidgetModel {
  @override
  String get type => HalfFieldWidget.widgetType;

  static const double defaultMidlineMarginMeters = 0.25;

  double _midlineMarginMeters = defaultMidlineMarginMeters;

  double get midlineMarginMeters => _midlineMarginMeters;

  set midlineMarginMeters(double value) {
    _midlineMarginMeters = value.abs();
    refresh();
  }

  /// The half currently shown, or null before the robot pose was first read.
  FieldHalf? currentHalf;

  HalfFieldWidgetModel({
    required super.ntConnection,
    required super.preferences,
    required super.topic,
    super.fieldGame,
    super.coordinateSystem,
    super.showOtherObjects,
    super.showTrajectories,
    super.robotWidthMeters,
    super.robotLengthMeters,
    super.fieldRotation,
    super.robotColor,
    super.trajectoryColor,
    super.showRobotOutsideWidget,
    double midlineMarginMeters = defaultMidlineMarginMeters,
    super.period,
  }) : _midlineMarginMeters = midlineMarginMeters.abs();

  HalfFieldWidgetModel.fromJson({
    required super.ntConnection,
    required super.preferences,
    required Map<String, dynamic> jsonData,
  }) : super.fromJson(jsonData: jsonData) {
    _midlineMarginMeters =
        (tryCast<num>(jsonData['midline_margin'])?.toDouble() ??
                defaultMidlineMarginMeters)
            .abs();
  }

  /// The robot's distance from the center line in meters, positive towards
  /// the blue alliance wall, whatever coordinate system the robot uses.
  double robotDistanceFromMidline() {
    final robot = getRobotObject();
    final double x = robot.x.isFinite ? robot.x : 0;
    final double y = robot.y.isFinite ? robot.y : 0;

    final (internalX, _, _) = CoordinateSystemConverter.convertToInternal(
      coordinateSystem,
      x,
      y,
      0,
      field,
    );
    return internalX;
  }

  /// Works out which half to show, switching only once the robot is past
  /// the center line by more than [midlineMarginMeters].
  FieldHalf updateHalf() {
    final double distance = robotDistanceFromMidline();

    if (currentHalf == null) {
      currentHalf = distance >= 0 ? FieldHalf.blue : FieldHalf.red;
    } else if (currentHalf == FieldHalf.red &&
        distance > _midlineMarginMeters) {
      currentHalf = FieldHalf.blue;
    } else if (currentHalf == FieldHalf.blue &&
        distance < -_midlineMarginMeters) {
      currentHalf = FieldHalf.red;
    }

    return currentHalf!;
  }

  @override
  void softDispose({bool deleting = false}) {
    super.softDispose(deleting: deleting);
    currentHalf = null;
  }

  @override
  Map<String, dynamic> toJson() => {
    ...super.toJson(),
    'midline_margin': _midlineMarginMeters,
  };

  @override
  List<Widget> getEditProperties(BuildContext context) => [
    ...super.getEditProperties(context),
    const SizedBox(height: 5),
    DialogTextInput(
      onSubmit: (value) {
        double? newMargin = double.tryParse(value);

        if (newMargin == null) {
          return;
        }
        midlineMarginMeters = newMargin;
      },
      formatter: TextFormatterBuilder.decimalTextFormatter(),
      label: 'Midline Switch Margin (meters)',
      initialText: _midlineMarginMeters.toString(),
    ),
  ];
}

/// Shows only the half of the field the robot is on, and slides to the other
/// half when the robot crosses the center line.
///
/// The full [FieldWidget] is drawn at twice the widget's size along the
/// field's length, and the widget shows the half that has the robot in it.
class HalfFieldWidget extends NTWidget {
  static const String widgetType = 'Half Field';

  const HalfFieldWidget({super.key});

  static const Duration switchDuration = Duration(milliseconds: 350);

  @override
  Widget build(BuildContext context) {
    HalfFieldWidgetModel model = cast(context.watch<NTWidgetModel>());

    // Direction of the field's +X (blue) axis on screen after field rotation.
    // Flutter's y axis points down, so a positive rotation turns clockwise.
    final double rotation = radians(model.fieldRotation);
    final double screenDx = cos(rotation);
    final double screenDy = sin(rotation);

    // Split across whichever screen axis the field's length runs along.
    final bool splitHorizontally = screenDx.abs() >= screenDy.abs();

    return LayoutBuilder(
      builder: (context, constraints) {
        final double width = constraints.maxWidth;
        final double height = constraints.maxHeight;

        return ClipRect(
          child: ListenableBuilder(
            listenable: model.robotSubscription,
            builder: (context, child) {
              final FieldHalf half = model.updateHalf();
              final double sign = half == FieldHalf.blue ? 1.0 : -1.0;

              final Alignment target = splitHorizontally
                  ? Alignment(sign * screenDx.sign, 0)
                  : Alignment(0, sign * screenDy.sign);

              return TweenAnimationBuilder<Alignment>(
                tween: AlignmentTween(end: target),
                duration: switchDuration,
                curve: Curves.easeInOut,
                child: child,
                builder: (context, alignment, child) => OverflowBox(
                  alignment: alignment,
                  minWidth: splitHorizontally ? width * 2 : width,
                  maxWidth: splitHorizontally ? width * 2 : width,
                  minHeight: splitHorizontally ? height : height * 2,
                  maxHeight: splitHorizontally ? height : height * 2,
                  child: child,
                ),
              );
            },
            child: const FieldWidget(),
          ),
        );
      },
    );
  }
}

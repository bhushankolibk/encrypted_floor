/// build_runner entry point. Do not import this from application code.
library;

import 'package:build/build.dart';
import 'package:source_gen/source_gen.dart';

import 'src/generator/encrypted_floor_generator.dart';

/// Creates the builder declared in build.yaml.
Builder encryptedFloorBuilder(BuilderOptions options) =>
    SharedPartBuilder([EncryptedFloorGenerator()], 'encrypted_floor');

/// The part of the agent that writes a review on a pull request of GitHub:
/// the last step of the Action loads it alone, without the Dart analyzer,
/// so that Dart starts in about a second.
library;

export 'src/github.dart';

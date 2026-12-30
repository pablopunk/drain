// The settings, as iOS lays them out: grouped rows and switches.
#import "Chrome.h"

@interface DrainSettings () <UITableViewDragDelegate>
@property(nonatomic) NSArray<NSDictionary *> *groups;
@end

@implementation DrainSettings

- (instancetype)init {
    if (!(self = [super initWithStyle:UITableViewStyleInsetGrouped])) return nil;
    self.navigationItem.title = @"Settings";
    self.navigationItem.largeTitleDisplayMode = UINavigationItemLargeTitleDisplayModeNever;
    return self;
}

// A long press lifts a category, to put it somewhere else among them.
- (void)viewDidLoad {
    [super viewDidLoad];
    self.tableView.dragDelegate = self;
    self.tableView.dragInteractionEnabled = YES;
}

- (void)show:(NSArray<NSDictionary *> *)groups {
    if ([groups isEqualToArray:self.groups] || self.tableView.hasActiveDrag) return;
    self.groups = groups;
    [self.tableView reloadData];
}

- (NSDictionary *)line:(NSIndexPath *)at { return self.groups[at.section][@"lines"][at.row]; }
- (NSInteger)numberOfSectionsInTableView:(UITableView *)table { return self.groups.count; }
- (NSInteger)tableView:(UITableView *)table numberOfRowsInSection:(NSInteger)section { return [self.groups[section][@"lines"] count]; }
- (NSString *)tableView:(UITableView *)table titleForHeaderInSection:(NSInteger)section { return self.groups[section][@"title"]; }
- (NSString *)tableView:(UITableView *)table titleForFooterInSection:(NSInteger)section {
    NSString *note = self.groups[section][@"note"];
    return note.length ? note : nil;
}

- (UITableViewCell *)tableView:(UITableView *)table cellForRowAtIndexPath:(NSIndexPath *)at {
    UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];
    NSDictionary *line = [self line:at];
    NSString *kind = line[@"kind"];
    UIListContentConfiguration *content = UIListContentConfiguration.valueCellConfiguration;
    content.text = line[@"label"];
    content.secondaryText = [line[@"detail"] length] ? line[@"detail"] : nil;
    if ([kind isEqualToString:@"add"]) content.textProperties.color = DrainAccent();
    cell.contentConfiguration = content;
    if ([kind isEqualToString:@"on"] || [kind isEqualToString:@"off"]) {
        UISwitch *toggle = [UISwitch new];
        toggle.on = [kind isEqualToString:@"on"];
        toggle.onTintColor = DrainAccent();
        toggle.accessibilityLabel = line[@"label"];
        NSString *act = line[@"act"];
        [toggle addAction:[UIAction actionWithHandler:^(UIAction *a) { DrainAct(act); }] forControlEvents:UIControlEventValueChanged];
        cell.accessoryView = toggle;
        cell.selectionStyle = UITableViewCellSelectionStyleNone;
    }
    if ([kind isEqualToString:@"move"]) {
        UIImageView *handle = [[UIImageView alloc] initWithImage:[UIImage systemImageNamed:@"line.3.horizontal"]];
        handle.tintColor = UIColor.tertiaryLabelColor;
        cell.accessoryView = handle;
        cell.accessibilityCustomActions = @[ [self action:@"Move up" at:at by:-1], [self action:@"Move down" at:at by:1] ];
    }
    return cell;
}

/// The rows of `section` that can be dragged, which are next to each other: the categories'.
- (NSRange)movable:(NSInteger)section {
    NSArray<NSDictionary *> *lines = self.groups[section][@"lines"];
    NSRange rows = NSMakeRange(0, 0);
    for (NSUInteger i = 0; i < lines.count; i++) {
        if (![lines[i][@"kind"] isEqualToString:@"move"]) continue;
        if (!rows.length) rows.location = i;
        rows.length++;
    }
    return rows;
}

/// Tells Blood that the category on row `from` is now on row `to`.
- (void)moved:(NSIndexPath *)from to:(NSInteger)to {
    NSInteger first = [self movable:from.section].location;
    DrainActOn(@"move_category", [NSString stringWithFormat:@"%ld\n%ld", (long)(from.row - first), (long)(to - first)]);
}

- (UIAccessibilityCustomAction *)action:(NSString *)name at:(NSIndexPath *)at by:(NSInteger)step {
    __weak DrainSettings *me = self;
    return [[UIAccessibilityCustomAction alloc] initWithName:name actionHandler:^BOOL(UIAccessibilityCustomAction *a) {
        if (!NSLocationInRange(at.row + step, [me movable:at.section])) return NO;
        [me moved:at to:at.row + step];
        return YES;
    }];
}

- (NSArray<UIDragItem *> *)tableView:(UITableView *)table itemsForBeginningDragSession:(id<UIDragSession>)session atIndexPath:(NSIndexPath *)at {
    if (![[self line:at][@"kind"] isEqualToString:@"move"]) return @[];
    return @[ [[UIDragItem alloc] initWithItemProvider:[NSItemProvider new]] ];
}

- (BOOL)tableView:(UITableView *)table canMoveRowAtIndexPath:(NSIndexPath *)at {
    return [[self line:at][@"kind"] isEqualToString:@"move"];
}

- (NSIndexPath *)tableView:(UITableView *)table targetIndexPathForMoveFromRowAtIndexPath:(NSIndexPath *)from
                                                                    toProposedIndexPath:(NSIndexPath *)to {
    NSRange rows = [self movable:from.section];
    NSInteger row = to.section < from.section ? rows.location : to.section > from.section ? NSMaxRange(rows) - 1
        : MAX((NSInteger)rows.location, MIN((NSInteger)NSMaxRange(rows) - 1, to.row));
    return [NSIndexPath indexPathForRow:row inSection:from.section];
}

- (void)tableView:(UITableView *)table moveRowAtIndexPath:(NSIndexPath *)from toIndexPath:(NSIndexPath *)to {
    // The rows as the table now has them, until Blood says so.
    NSMutableArray *groups = [self.groups mutableCopy];
    NSMutableDictionary *group = [groups[from.section] mutableCopy];
    NSMutableArray *lines = [group[@"lines"] mutableCopy];
    NSDictionary *line = lines[from.row];
    [lines removeObjectAtIndex:from.row];
    [lines insertObject:line atIndex:to.row];
    group[@"lines"] = lines;
    groups[from.section] = group;
    [self moved:from to:to.row];
    self.groups = groups;
}

- (void)tableView:(UITableView *)table didSelectRowAtIndexPath:(NSIndexPath *)at {
    [table deselectRowAtIndexPath:at animated:YES];
    NSDictionary *line = [self line:at];
    NSString *kind = line[@"kind"];
    if (![kind isEqualToString:@"on"] && ![kind isEqualToString:@"off"]) {
        // The table and not the cell, which a reload replaces.
        DrainTapped(table, [table rectForRowAtIndexPath:at]);
        DrainAct(line[@"act"]);
    }
}

@end

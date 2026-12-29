// The settings, as iOS lays them out: grouped rows and switches.
#import "Chrome.h"

@interface DrainSettings ()
@property(nonatomic) NSArray<NSDictionary *> *groups;
@end

@implementation DrainSettings

- (instancetype)init {
    if (!(self = [super initWithStyle:UITableViewStyleInsetGrouped])) return nil;
    self.navigationItem.title = @"Settings";
    self.navigationItem.largeTitleDisplayMode = UINavigationItemLargeTitleDisplayModeNever;
    return self;
}

- (void)show:(NSArray<NSDictionary *> *)groups {
    if ([groups isEqualToArray:self.groups]) return;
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
    return cell;
}

- (void)tableView:(UITableView *)table didSelectRowAtIndexPath:(NSIndexPath *)at {
    [table deselectRowAtIndexPath:at animated:YES];
    NSDictionary *line = [self line:at];
    NSString *kind = line[@"kind"];
    if (![kind isEqualToString:@"on"] && ![kind isEqualToString:@"off"]) DrainAct(line[@"act"]);
}

@end

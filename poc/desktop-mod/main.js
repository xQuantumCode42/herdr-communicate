import { View, div } from 'gpui-kit';
import { agents, closeOverlay, focused, props, theme } from 'herdr';

export default class CommunicationProbe extends View {
  render() {
    const context = focused();
    const rows = agents();
    const overlay = props()?.overlay;
    return div().id('communication-probe').p(12).text_color(theme().foreground)
      .on_key_down((event, cx) => {
        if (event.key === 'escape' && overlay) {
          closeOverlay(overlay);
          cx.stop_propagation();
        }
      })
      .child('Terminal ' + (context?.terminal ?? '—'))
      .child('Agents ' + rows.length);
  }
}

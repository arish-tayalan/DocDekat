import { Linking, Platform } from 'react-native';

// Opens a short-lived file link (a signed URL) that has to be fetched first.
//
// On the WEB, Safari (iPhone) blocks a new tab that is opened after a network wait, so the tab is opened
// straight away on the tap (blank) and pointed at the file once the link arrives. On the phone app the link
// just opens in the browser.
export async function openFileFrom(getUrl: () => Promise<string>): Promise<void> {
  if (Platform.OS === 'web') {
    const tab = window.open('', '_blank');
    try {
      const url = await getUrl();
      if (tab) tab.location.href = url;
      else window.location.href = url; // pop-ups fully blocked: open in this tab
    } catch (e) {
      tab?.close();
      throw e;
    }
    return;
  }
  await Linking.openURL(await getUrl());
}
